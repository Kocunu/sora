// SPDX-License-Identifier: GPL-3.0-or-later
#include "video_core/sora_texture_cache.h"

#include <algorithm>
#include <array>
#include <charconv>
#include <condition_variable>
#include <cstdio>
#include <deque>
#include <filesystem>
#include <sys/stat.h>
#include <list>
#include <mutex>
#include <thread>
#include <unordered_map>
#include <xxhash.h>
#include <fcntl.h>
#include <unistd.h>

namespace SoraCache {
namespace {
namespace fs = std::filesystem;
constexpr size_t MiB = 1024 * 1024;
constexpr size_t MaxTexture = 64 * MiB;
constexpr size_t MaxEntries = 32768;
constexpr uint64_t Magic = 0x534F524152474201; // SORA RGB, version 1
using Header = std::array<uint64_t, 4>;

std::string Name(uint64_t key) {
    char name[32];
    std::snprintf(name, sizeof(name), "%016llx.rgba", static_cast<unsigned long long>(key));
    return name;
}

bool Parse(const std::string& name, uint64_t& key) {
    if (name.size() != 21 || !name.ends_with(".rgba")) return false;
    auto end = name.data() + 16;
    return std::from_chars(name.data(), end, key, 16).ptr == end && Name(key) == name;
}

bool Directory(const fs::path& path) {
    std::error_code ec;
    return fs::is_directory(fs::symlink_status(path, ec));
}

// Keep metadata in memory. An empty image denotes an entry backed by disk.
struct Lru {
    struct Entry {
        size_t size;
        Image image;
        std::list<uint64_t>::iterator position;
    };
    std::list<uint64_t> order;
    std::unordered_map<uint64_t, Entry> entries;
    size_t used{}, limit{};

    void Drop(uint64_t key) {
        if (auto it = entries.find(key); it != entries.end()) {
            used -= it->second.size;
            order.erase(it->second.position);
            entries.erase(it);
        }
    }

    void Insert(uint64_t key, size_t size, Image data = {}) {
        Drop(key);
        order.push_front(key);
        entries.emplace(key, Entry{size, std::move(data), order.begin()});
        used += size;
    }

    Entry* Get(uint64_t key) {
        auto it = entries.find(key);
        if (it == entries.end()) return nullptr;
        order.splice(order.begin(), order, it->second.position);
        return &it->second;
    }

    void Remember(uint64_t key, const Image& data) {
        if (data->size() > limit) return;
        Insert(key, data->size(), data);
        while (used > limit || entries.size() > MaxEntries) Drop(order.back());
    }
};

struct Cache {
    std::mutex mutex;
    std::condition_variable ready;
    std::deque<std::pair<uint64_t, Image>> pending;
    size_t queued{};
    bool stopping{};
    Lru disk, ram;
    uint64_t title{}, generation{1}, hits{}, misses{};
    fs::path root, dir;
    std::thread writer;

    ~Cache() { Stop(); }

    void Stop() {
        if (!writer.joinable()) return;
        {
            std::lock_guard lock(mutex);
            stopping = true;
        }
        ready.notify_one();
        writer.join();
    }

    void Trim(size_t reserve) {
        while (!disk.order.empty() && (disk.used + reserve > disk.limit ||
               disk.entries.size() + (reserve > 0) > MaxEntries)) {
            const auto key = disk.order.back();
            std::error_code ec;
            fs::remove(dir / Name(key), ec);
            if (ec) {
                disk.limit = 0;
                break;
            }
            disk.Drop(key);
        }
    }

    void Index() {
        std::error_code ec;
        fs::create_directories(dir, ec);
        if (ec || !Directory(root) || !Directory(dir)) {
            disk.limit = 0;
            return;
        }
        struct Item { fs::file_time_type time; uint64_t key; size_t size; };
        std::vector<Item> items;
        for (fs::directory_iterator it(dir, ec); !ec && it != fs::directory_iterator(); it.increment(ec)) {
            uint64_t key{};
            if (!Parse(it->path().filename().string(), key)) continue;
            if (!fs::is_regular_file(it->symlink_status(ec)) || ec) continue;
            const auto size = it->file_size(ec);
            if (ec) break;
            const auto time = it->last_write_time(ec);
            if (ec || items.size() >= MaxEntries) {
                disk.limit = 0;
                return;
            }
            items.push_back({time, key, size});
        }
        if (ec) {
            disk.limit = 0;
            return;
        }
        std::sort(items.begin(), items.end(), [](const Item& a, const Item& b) {
            return a.time < b.time;
        });
        for (const auto& item : items) disk.Insert(item.key, item.size);
        Trim(0);
    }

    void Run() {
        std::unique_lock lock(mutex);
        for (;;) {
            ready.wait(lock, [&] { return stopping || !pending.empty(); });
            if (pending.empty()) return;
            auto [key, data] = std::move(pending.front());
            pending.pop_front();
            queued -= data->size();
            const auto size = sizeof(Header) + data->size();
            Trim(size);
            if (size > disk.limit) continue;

            // Never wait on GPU work. Write privately and publish only complete files.
            lock.unlock();
            auto temp = (dir / ".sora-XXXXXX").string();
            const int fd = mkstemp(temp.data());
            bool ok = false;
            if (fd >= 0) {
                const Header h{Magic, key, data->size(), XXH3_64bits(data->data(), data->size())};
                ok = write(fd, h.data(), sizeof(h)) == sizeof(h) &&
                     write(fd, data->data(), data->size()) == static_cast<ssize_t>(data->size());
                ok = close(fd) == 0 && ok;
                std::error_code ec;
                if (ok) fs::rename(temp, dir / Name(key), ec);
                ok = ok && !ec;
                if (!ok) fs::remove(temp, ec);
            }
            lock.lock();
            if (ok) disk.Insert(key, size);
        }
    }
};

Cache& State() {
    static Cache cache;
    return cache;
}
std::mutex lifecycle;

void Start(Cache& cache) {
    if (cache.disk.limit && !cache.root.empty() && cache.title) {
        cache.Index();
        if (cache.disk.limit) cache.writer = std::thread([&cache] { cache.Run(); });
    } else {
        cache.disk.limit = 0;
    }
}
} // namespace

void Configure(std::string root, uint64_t title, unsigned diskMiB, unsigned ramMiB) {
    std::lock_guard control(lifecycle);
    auto& cache = State();
    cache.Stop();
    std::lock_guard lock(cache.mutex);
    ++cache.generation;
    cache.hits = cache.misses = 0;
    cache.stopping = false;
    cache.title = title;
    cache.root = std::move(root);
    cache.dir = cache.root / std::to_string(title);
    cache.ram = {};
    cache.disk = {};
    cache.ram.limit = std::min(ramMiB, 1024u) * MiB;
    cache.disk.limit = std::min(diskMiB, 2048u) * MiB;
    Start(cache);
}

Image Find(uint64_t key, size_t expectedBytes) {
    auto& cache = State();
    std::unique_lock lock(cache.mutex);
    if (!expectedBytes || expectedBytes > MaxTexture || expectedBytes % 4) return {};
    if (auto* entry = cache.ram.Get(key); entry && entry->size == expectedBytes) {
        ++cache.hits;
        return entry->image;
    }
    const auto* entry = cache.disk.Get(key);
    if (!entry || entry->size != expectedBytes + sizeof(Header)) {
        ++cache.misses;
        return {};
    }
    const auto file = cache.dir / Name(key);
    const auto generation = cache.generation;
    lock.unlock();
    const int fd = open(file.c_str(), O_RDONLY | O_NOFOLLOW | O_NONBLOCK);
    Header header{};
    Image result;
    if (fd >= 0) {
        if (read(fd, header.data(), sizeof(header)) == sizeof(header) &&
            header[0] == Magic && header[1] == key && header[2] == expectedBytes) {
            auto bytes = std::make_shared<Bytes>(expectedBytes);
            if (read(fd, bytes->data(), expectedBytes) == static_cast<ssize_t>(expectedBytes) &&
                XXH3_64bits(bytes->data(), bytes->size()) == header[3]) {
                result = std::move(bytes);
                futimens(fd, nullptr);
            }
        }
        close(fd);
    }
    lock.lock();
    if (generation != cache.generation) return {};
    if (result) {
        ++cache.hits;
        cache.ram.Remember(key, result);
    } else {
        ++cache.misses;
    }
    return result;
}

void Store(uint64_t key, Bytes bytes, uint64_t generation) {
    auto& cache = State();
    std::lock_guard lock(cache.mutex);
    if (generation != cache.generation || cache.stopping || bytes.empty() ||
        bytes.size() > MaxTexture || bytes.size() % 4) return;
    auto data = std::make_shared<const Bytes>(std::move(bytes));
    cache.ram.Remember(key, data);
    if (data->size() + sizeof(Header) <= cache.disk.limit && cache.pending.size() < 128 &&
        cache.queued + data->size() <= MaxTexture) {
        cache.queued += data->size();
        cache.pending.emplace_back(key, std::move(data));
        cache.ready.notify_one();
    }
}

void Store(uint64_t key, Bytes bytes) {
    Store(key, std::move(bytes), Generation());
}

void Clear(uint64_t title) {
    std::lock_guard control(lifecycle);
    auto& cache = State();
    std::unique_lock lock(cache.mutex);
    if (!title || cache.root.empty()) return;
    const bool active = cache.title == title;
    if (active) {
        lock.unlock();
        cache.Stop();
        lock.lock();
        ++cache.generation;
        cache.hits = cache.misses = 0;
        cache.stopping = false;
        const auto ram = cache.ram.limit, disk = cache.disk.limit;
        cache.ram = {};
        cache.disk = {};
        cache.ram.limit = ram;
        cache.disk.limit = disk;
    }
    const auto dir = cache.root / std::to_string(title);
    if (Directory(cache.root) && Directory(dir)) {
        std::error_code ec;
        for (fs::directory_iterator it(dir, ec); !ec && it != fs::directory_iterator(); it.increment(ec)) {
            uint64_t key{};
            if (Parse(it->path().filename().string(), key) && fs::is_regular_file(it->symlink_status(ec))) {
                fs::remove(it->path(), ec);
            }
        }
    }
    if (active) Start(cache);
}

uint64_t Generation() { auto& c = State(); std::lock_guard lock(c.mutex); return c.generation; }
uint64_t Hits() { auto& c = State(); std::lock_guard lock(c.mutex); return c.hits; }
uint64_t Misses() { auto& c = State(); std::lock_guard lock(c.mutex); return c.misses; }
uint64_t MemoryUsed() { auto& c = State(); std::lock_guard lock(c.mutex); return c.ram.used; }
} // namespace SoraCache
