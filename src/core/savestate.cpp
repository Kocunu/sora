// Copyright 2020-2026 Citra Emulator Project / Azahar Emulator Project
// Licensed under GPLv3 or any later version
// Refer to the LICENSE.txt file included.

#ifdef SORA_NATIVE
#include <filesystem>
#include <cstdio>
#include "core/file_sys/archive_source_sd_savedata.h"
#include "core/file_sys/archive_extsavedata.h"
#include "common/hash.h"
#include "common/settings.h"
#include "core/hle/service/am/am.h"
#include "core/hle/service/fs/archive.h"
#include "core/file_sys/title_metadata.h"
#endif
#include <chrono>
#include <sstream>
#include <cryptopp/hex.h>
#include <fmt/ranges.h>
#include "common/archives.h"
#include "common/file_util.h"
#include "common/logging/log.h"
#include "common/scm_rev.h"
#include "common/swap.h"
#include "common/zstd_compression.h"
#include "core/core.h"
#include "core/loader/loader.h"
#include "core/movie.h"
#include "core/savestate.h"
#include "network/network.h"

namespace Core {

#pragma pack(push, 1)
struct CSTHeader {
    std::array<u8, 4> filetype{};    /// Unique Identifier to check the file type (always "CST"0x1B)
    u64_le program_id{};             /// ID of the ROM being executed. Also called title_id
    std::array<u8, 20> revision{};   /// Git hash of the revision this savestate was created with
    u64_le time{};                   /// The time when this save state was created
    std::array<u8, 20> build_name{}; /// The build name (Canary/Nightly) with the version number
    u32_le zero{};                   /// Should be zero, just in case.
    std::array<u8, 20> build_version{}; /// Latest build version, used as compatibility.
    u32_le zero_2{};                    /// Should be zero, just in case.

    std::array<u8, 168> reserved{}; /// Make heading 256 bytes so it has consistent size
};
static_assert(sizeof(CSTHeader) == 256, "CSTHeader should be 256 bytes");
#pragma pack(pop)

constexpr std::array<u8, 4> header_magic_bytes{{'C', 'S', 'T', 0x1B}};

static std::string GetSaveStatePath(u64 program_id, u64 movie_id, u32 slot) {
    if (movie_id) {
        return fmt::format("{}{:016X}.movie{:016X}.{:02d}.cst",
                           FileUtil::GetUserPath(FileUtil::UserPath::StatesDir), program_id,
                           movie_id, slot);
    } else {
        return fmt::format("{}{:016X}.{:02d}.cst",
                           FileUtil::GetUserPath(FileUtil::UserPath::StatesDir), program_id, slot);
    }
}

#ifdef SORA_NATIVE
// Save states restore guest memory, not files. Keep a separate copy of the
// current permanent data before older guest memory can issue any writes.
static void BackupSaveFiles(u64 id, Loader::AppLoader& loader) {
    namespace fs = std::filesystem;
    const auto& sd = FileUtil::GetUserPath(FileUtil::UserPath::SDMCDir);
    const fs::path data = fs::path(FileSys::ArchiveSource_SDSaveData::GetSaveDataPathFor(sd, id))
                              .parent_path().parent_path();
    u64 extra_id{};
    fs::path extra;
    if (loader.ReadExtdataId(extra_id) == Loader::ResultStatus::Success && extra_id != 0) {
        extra = fs::path(FileSys::GetExtDataPathFromId(sd, extra_id)).parent_path();
    }
    const auto root = fs::path(FileUtil::GetUserPath(FileUtil::UserPath::UserDir));
    const auto parent = root / "Backups" / fmt::format("{:016X}", id);
    const auto stamp = std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::system_clock::now().time_since_epoch()).count();
    const auto final_path = parent / std::to_string(stamp);
    const auto stage = parent / fmt::format(".{}.incomplete", stamp);
    auto check_path = [&root](const fs::path& path) {
        fs::path current = root;
        const auto relative = path.lexically_relative(root);
        if (relative.empty() || *relative.begin() == "..")
            throw std::runtime_error("Invalid backup location");
        for (const auto& part : relative) {
            current /= part;
            if (fs::is_symlink(current)) throw std::runtime_error("Unsafe save path");
        }
    };
    check_path(data);
    if (!extra.empty()) check_path(extra);
    if (!fs::exists(data) && (extra.empty() || !fs::exists(extra))) return;
    check_path(parent);
    if (std::fflush(nullptr) != 0) throw std::runtime_error("Failed to flush save files");
    fs::create_directories(parent);
    if (!fs::create_directory(stage)) throw std::runtime_error("Backup already in progress");
    try {
        auto copy = [&](const fs::path& source, const char* name) {
            if (source.empty() || !fs::exists(source)) return;
            fs::create_directory(stage / name);
            for (const auto& entry : fs::recursive_directory_iterator(source)) {
                const auto dest = stage / name / entry.path().lexically_relative(source);
                if (entry.is_symlink()) throw std::runtime_error("Unsafe link in save data");
                if (entry.is_directory()) {
                    fs::create_directory(dest);
                } else if (entry.is_regular_file()) {
                    fs::copy_file(entry.path(), dest);
                } else {
                    throw std::runtime_error("Unknown file in save data");
                }
            }
        };
        copy(data, "data");
        copy(extra, "extdata");
        fs::rename(stage, final_path);
    } catch (...) {
        std::error_code ec;
        fs::remove_all(stage, ec);
        throw;
    }
}

// Preserve the CST layout. SORA requires a matching schema, game revision,
// renderer and payload checksum before the core is allowed to shut down.
static std::array<u8, 168> StateIdentity(u64 id, const std::vector<u8>& payload) {
    if (Settings::values.audio_emulation.GetValue() != Settings::AudioEmulation::HLE)
        throw std::runtime_error("Save states require HLE audio.");
    const auto rom = FileUtil::GetCurrentRomPath();
    std::error_code ec;
    const auto stamp = std::filesystem::last_write_time(rom, ec);
    if (ec) throw std::runtime_error("Cannot verify the game file.");
    const auto version = [](u64 tid) -> u64 {
        const auto path = Service::AM::GetTitleMetadataPath(Service::FS::MediaType::SDMC, tid);
        if (!FileUtil::Exists(path)) return 0;
        FileSys::TitleMetadata tmd;
        if (tmd.Load(path) != Loader::ResultStatus::Success || tmd.GetTitleID() != tid)
            throw std::runtime_error("Invalid title metadata.");
        return 1ULL + tmd.GetTitleVersion();
    };
    const u64 fields[] = {2, id, FileUtil::GetSize(rom),
                          static_cast<u64>(stamp.time_since_epoch().count()),
                          Common::ComputeHash64(rom.data(), rom.size()),
                          version(id), version(id | 0x0000000e00000000ULL),
                          static_cast<u64>(Settings::GetWorkingGraphicsAPI()),
                          Common::ComputeHash64(payload.data(), payload.size()),
                          static_cast<u64>(Settings::values.use_cpu_jit.GetValue()),
                          static_cast<u64>(Settings::values.is_new_3ds.GetValue()),
                          static_cast<u64>(Settings::values.cpu_clock_percentage.GetValue())};
    std::array<u8, 168> identity{};
    std::memcpy(identity.data(), fields, sizeof(fields));
    return identity;
}
#endif

static bool ValidateSaveState(const CSTHeader& header, SaveStateInfo& info, u64 program_id,
                              u64 movie_id) {
    const auto path = GetSaveStatePath(program_id, movie_id, info.slot);
    if (header.filetype != header_magic_bytes) {
        LOG_WARNING(Core, "Invalid save state file {}", path);
        return false;
    }
    info.time = header.time;

    if (header.program_id != program_id) {
        LOG_WARNING(Core, "Save state file isn't for the current game {}", path);
        return false;
    }
    const std::string revision = fmt::format("{:02x}", fmt::join(header.revision, ""));
    const std::string build_name =
        header.zero == 0 ? std::string(reinterpret_cast<const char*>(header.build_name.data()), strnlen(reinterpret_cast<const char*>(header.build_name.data()), header.build_name.size())) : "";
    const std::string build_version =
        header.zero_2 == 0 ? std::string(reinterpret_cast<const char*>(header.build_version.data()), strnlen(reinterpret_cast<const char*>(header.build_version.data()), header.build_version.size())) : "";

    // Keep compatibility restricted to tested predecessor revisions.
    // Each uses the same v2 archive layout. Never infer ABI from a version string.
    bool compatible = revision == Common::g_scm_rev;
#ifdef SORA_NATIVE
    compatible |= revision == "56d988ee0a4dc2fc2597ead299b2c6188e4cf03e";
    compatible |= revision == "29e40c20d9b817c76bc7645bbc4bdb243ec0a729"; // 0.5.1 release
    compatible |= revision == "4fe02988263132ae7b696fde86613b03ca55f843"; // 0.5.1 public tag
    compatible |= revision == "399136e3d9638ac42634bd5f2e281d61427e4b84"; // 0.5.0
    compatible |= revision == "dbd2b0149c9b970120fd9e8cc3648026c5bc358d"; // 0.5.0 alpha 1
    compatible |= revision == "1c65c268bc1319a0e5103cc215ff3af6c13cc4ce"; // 0.4.1 RC1
    compatible |= revision == "058bb45567bf2d98853e0185c9562f7c022b369c"; // pre-sharpening build
    compatible |= revision == "10cbc18f8c9d7d8a5518cf7d6f31e62e1ad26b2f"; // 0.4.1 preview
    compatible |= revision == "07c2878d9c42409b1e1459ecdf30479d7ad26f12"; // 0.4.0
    compatible |= revision == "ded67846b7851409fd974378885bc6cb22d3e986"; // 0.4.0-beta
    compatible |= revision == "4595c13205172223ea5c7ce5d94e0b4e2079d411"; // 0.4.0-alpha.2
    compatible |= revision == "15f68fb937024f1dbe8b3a1b778acbf491a01a37"; // 0.4.0-alpha.1
    compatible |= revision == "7fc179def546ffa188075f7bbb074b420b65eab0";
    compatible |= revision == "17ffb4007694ea1c5aea378327c888d35c1292cc";
#endif
    if (compatible) {
        info.status = SaveStateInfo::ValidationStatus::OK;
    } else {
        info.build_name = build_name;
        info.build_version = build_version;

        info.status = Common::g_build_version == info.build_version
                          ? SaveStateInfo::ValidationStatus::RevisionMismatch
                          : SaveStateInfo::ValidationStatus::BuildMismatch;
    }
    return true;
}

std::vector<SaveStateInfo> ListSaveStates(u64 program_id, u64 movie_id) {
    std::vector<SaveStateInfo> result;
    result.reserve(SaveStateSlotCount);
    for (u32 slot = 0; slot <= SaveStateSlotCount; ++slot) {
        const auto path = GetSaveStatePath(program_id, movie_id, slot);
        if (!FileUtil::Exists(path)) {
            continue;
        }

        SaveStateInfo info;
        info.slot = slot;

        FileUtil::IOFile file(path, "rb");
        if (!file) {
            LOG_ERROR(Core, "Could not open file {}", path);
            continue;
        }
        CSTHeader header;
        if (file.GetSize() < sizeof(header)) {
            LOG_ERROR(Core, "File too small {}", path);
            continue;
        }
        if (file.ReadBytes(&header, sizeof(header)) != sizeof(header)) {
            LOG_ERROR(Core, "Could not read from file {}", path);
            continue;
        }
        if (!ValidateSaveState(header, info, program_id, movie_id)) {
            continue;
        }

        result.emplace_back(std::move(info));
    }
    return result;
}

SaveStateInfo GetSaveStateInfo(u64 program_id, u64 movie_id, u32 slot) {
    SaveStateInfo info{};
    info.slot = std::numeric_limits<u32>::max();

    const auto path = GetSaveStatePath(program_id, movie_id, slot);
    if (!FileUtil::Exists(path)) {
        return info;
    }

    FileUtil::IOFile file(path, "rb");
    if (!file) {
        LOG_ERROR(Core, "Could not open file {}", path);
        return info;
    }
    CSTHeader header;
    if (file.GetSize() < sizeof(header)) {
        LOG_ERROR(Core, "File too small {}", path);
        return info;
    }
    if (file.ReadBytes(&header, sizeof(header)) != sizeof(header)) {
        LOG_ERROR(Core, "Could not read from file {}", path);
        return info;
    }
    if (ValidateSaveState(header, info, program_id, movie_id)) {
        info.slot = slot;
    }
    return info;
}

void System::SaveState(u32 slot) const {
    if (app_loader) {
        if (!app_loader->SupportsSaveStates()) {
            throw std::runtime_error("Savestates are not supported by the current application "
                                     "loader (Artic Base).");
        }
    }

    std::ostringstream sstream{std::ios_base::binary};
    // Serialize
    oarchive oa{sstream};
    oa&* this;

    const std::string& str{sstream.str()};
    const auto data = std::span<const u8>{reinterpret_cast<const u8*>(str.data()), str.size()};
    auto buffer = Common::Compression::CompressDataZSTDDefault(data);

    const u64 movie_id = movie.GetCurrentMovieID();
    const auto path = GetSaveStatePath(title_id, movie_id, slot);
    if (!FileUtil::CreateFullPath(path)) {
        throw std::runtime_error("Could not create path " + path);
    }

    if (buffer.empty()) throw std::runtime_error("State compression failed");
#ifdef SORA_NATIVE
    const auto identity = StateIdentity(title_id, buffer);
#endif
    const auto staging = path + ".tmp";
    FileUtil::IOFile file(staging, "wb");
    if (!file) {
        throw std::runtime_error("Could not open file " + path);
    }

    CSTHeader header{};
#ifdef SORA_NATIVE
    header.reserved = identity;
#endif
    header.filetype = header_magic_bytes;
    header.program_id = title_id;
    std::string rev_bytes;
    CryptoPP::StringSource ss(Common::g_scm_rev, true,
                              new CryptoPP::HexDecoder(new CryptoPP::StringSink(rev_bytes)));
    std::memcpy(header.revision.data(), rev_bytes.data(), sizeof(header.revision));
    header.time = std::chrono::duration_cast<std::chrono::seconds>(
                      std::chrono::system_clock::now().time_since_epoch())
                      .count();
    const std::string build_fullname = Common::g_build_fullname;
    std::memset(header.build_name.data(), 0, sizeof(header.build_name));
    std::memcpy(header.build_name.data(), build_fullname.c_str(),
                std::min(build_fullname.length(), sizeof(header.build_name) - 1));

    if (file.WriteBytes(&header, sizeof(header)) != sizeof(header) ||
        file.WriteBytes(buffer.data(), buffer.size()) != buffer.size() ||
        !file.Flush() || !file.Close() || !FileUtil::Rename(staging, path)) {
        throw std::runtime_error("Could not write to file " + path);
    }
}

void System::LoadState(u32 slot) {
    if (app_loader) {
        if (!app_loader->SupportsSaveStates()) {
            throw std::runtime_error("Savestates are not supported by the current application "
                                     "loader (Artic Base)");
        }
    }
    auto room_member = Network::GetRoomMember().lock();
    if (room_member && room_member->IsConnected()) {
        throw std::runtime_error("Unable to load while connected to multiplayer");
    }

    const u64 movie_id = movie.GetCurrentMovieID();
    const auto path = GetSaveStatePath(title_id, movie_id, slot);

    std::vector<u8> decompressed;
    {
        const auto size = FileUtil::GetSize(path);
        if (size <= sizeof(CSTHeader) || size > (1ULL << 30))
            throw std::runtime_error("Invalid state length");
        std::vector<u8> buffer(size - sizeof(CSTHeader));

        FileUtil::IOFile file(path, "rb");

        // load header
        CSTHeader header;
        if (file.ReadBytes(&header, sizeof(header)) != sizeof(header)) {
            throw std::runtime_error("Could not read from file at " + path);
        }

        // validate header
        SaveStateInfo info;
        info.slot = slot;
        if (!ValidateSaveState(header, info, title_id, movie_id) ||
            info.status == SaveStateInfo::ValidationStatus::BuildMismatch) {
            throw std::runtime_error("Invalid savestate");
        }

        if (file.ReadBytes(buffer.data(), buffer.size()) != buffer.size()) {
            throw std::runtime_error("Could not read from file at " + path);
        }
#ifdef SORA_NATIVE
        if (info.status != SaveStateInfo::ValidationStatus::OK)
            throw std::runtime_error("Incompatible SORA build.");
        const auto expected = StateIdentity(title_id, buffer);
        if (header.reserved != expected) {
            if (std::memcmp(header.reserved.data() + 8 * sizeof(u64),
                            expected.data() + 8 * sizeof(u64), sizeof(u64)) != 0)
                throw std::runtime_error("Save state checksum mismatch.");
            throw std::runtime_error("State requires the original game file, update, renderer and CPU configuration.");
        }
#endif
        if (Common::Compression::GetDecompressedSize(buffer) > (1ULL << 30))
            throw std::runtime_error("Invalid state size");
        decompressed = Common::Compression::DecompressDataZSTD(buffer);
        if (decompressed.empty()) throw std::runtime_error("State decompression failed");
#ifdef SORA_NATIVE
        // Never replace the file being restored, even when undoing a load.
        if (!app_loader) throw std::runtime_error("Missing game loader");
        BackupSaveFiles(title_id, *app_loader);
        SaveState(slot == 11 ? 12 : 11);
#endif
    }
    std::istringstream sstream{
        std::string{reinterpret_cast<char*>(decompressed.data()), decompressed.size()},
        std::ios_base::binary};
    decompressed.clear();

    // Deserialize
    iarchive ia{sstream};
    ia&* this;
}

std::vector<u8> System::SaveStateBuffer() const {
    std::ostringstream sstream{std::ios_base::binary};
    // Serialize
    oarchive oa{sstream};
    oa&* this;

    const std::string& str{sstream.str()};
    const auto data = std::span<const u8>{reinterpret_cast<const u8*>(str.data()), str.size()};
    auto buffer = Common::Compression::CompressDataZSTDDefault(data);

    CSTHeader header{};
    header.filetype = header_magic_bytes;
    header.program_id = title_id;
    std::string rev_bytes;
    CryptoPP::StringSource ss(Common::g_scm_rev, true,
                              new CryptoPP::HexDecoder(new CryptoPP::StringSink(rev_bytes)));
    std::memcpy(header.revision.data(), rev_bytes.data(), sizeof(header.revision));
    header.time = std::chrono::duration_cast<std::chrono::seconds>(
                      std::chrono::system_clock::now().time_since_epoch())
                      .count();
    const std::string build_fullname = Common::g_build_fullname;
    std::memset(header.build_name.data(), 0, sizeof(header.build_name));
    std::memcpy(header.build_name.data(), build_fullname.c_str(),
                std::min(build_fullname.length(), sizeof(header.build_name) - 1));

    const std::string build_version = Common::g_build_version;
    std::memset(header.build_version.data(), 0, sizeof(header.build_version));
    std::memcpy(header.build_version.data(), build_version.c_str(),
                std::min(build_version.length(), sizeof(header.build_version) - 1));

    std::vector<u8> result((u8*)&header, (u8*)&header + sizeof(header));
    std::copy(buffer.begin(), buffer.end(), std::back_inserter(result));

    return result;
}

bool System::LoadStateBuffer(std::vector<u8> buffer) {
    CSTHeader header;

    if (buffer.size() < sizeof(header)) {
        LOG_ERROR(Core, "Save state too small");
        return false;
    }

    header = *((CSTHeader*)buffer.data());

    if (header.filetype != header_magic_bytes) {
        LOG_ERROR(Core, "Invalid save state");
        return false;
    }

    if (header.program_id != title_id) {
        LOG_ERROR(Core, "Save state isn't for the current game");
        return false;
    }
    std::string revision = fmt::format("{:02x}", fmt::join(header.revision, ""));
    if (revision != Common::g_scm_rev) {
        LOG_ERROR(Core,
                  "Save state file created from a different revision (core: {}, savestate: {})",
                  Common::g_scm_rev, revision);
        return false;
    }

    std::vector<u8> state(buffer.begin() + sizeof(CSTHeader), buffer.end());
    auto decompressed = Common::Compression::DecompressDataZSTD(state);

    std::istringstream sstream{
        std::string{reinterpret_cast<char*>(decompressed.data()), decompressed.size()},
        std::ios_base::binary};
    decompressed.clear();

    // Deserialize
    iarchive ia{sstream};
    ia&* this;

    return true;
}

} // namespace Core
