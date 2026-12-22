// SPDX-License-Identifier: GPL-3.0-or-later
#import "SoraTools.h"
#include <atomic>
#include <mutex>
#include <string>
#include <vector>
#include "common/file_util.h"
#include "core/cheats/cheats.h"
#include "core/cheats/gateway_cheat.h"
#include "core/core.h"
#include "core/hle/kernel/kernel.h"
#include "core/hle/service/nfc/nfc.h"
#include "core/hle/service/sm/sm.h"
#include "core/loader/loader.h"
#include "network/network.h"

namespace {
std::mutex queue_mutex;
std::atomic<bool> pending{false};
NSDictionary* request = nil;
bool running = false;

void Reply(NSDictionary* task, NSString* error, NSArray* entries = @[]) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:@"SoraToolsResult" object:nil
            userInfo:@{@"id": task[@"id"], @"error": error, @"entries": entries}];
    });
}

NSString* Tag(Core::System& sys, NSString* path) {
    auto nfc = sys.ServiceManager().GetService<Service::NFC::Module::Interface>("nfc:u");
    if (!nfc) return @"nfc";
    std::scoped_lock lock{sys.Kernel().GetHLELock()};
    if (!path) {
        if (!nfc->IsTagActive()) return @"absent";
        nfc->RemoveAmiibo();
        return @"";
    }
    if (nfc->IsTagActive()) return @"active";
    if (!nfc->IsSearchingForAmiibos()) return @"search";
    return nfc->LoadAmiibo(path.fileSystemRepresentation) ? @"" : @"tag";
}

using Entry = std::shared_ptr<Cheats::CheatBase>;
NSString* Persist(u64 title, const std::vector<Entry>& cheats) {
    const auto& base = FileUtil::GetUserPath(FileUtil::UserPath::CheatsDir);
    NSString* dir = [NSString stringWithUTF8String:base.c_str()];
    NSFileManager* fm = NSFileManager.defaultManager;
    if (!dir.length || ![dir.stringByStandardizingPath isEqual:dir.stringByResolvingSymlinksInPath] ||
        ![fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nullptr]) {
        return @"write";
    }
    NSString* path = [dir stringByAppendingPathComponent:
        [NSString stringWithFormat:@"%016llX.txt", static_cast<unsigned long long>(title)]];
    std::string text;
    for (const auto& entry : cheats) text += entry->ToString();
    NSData* bytes = [NSData dataWithBytes:text.data() length:text.size()];
    if ([fm fileExistsAtPath:path]) {
        NSString* backup = [path stringByAppendingString:@".bak"];
        NSData* original = [NSData dataWithContentsOfFile:path];
        if (!original || ![original writeToFile:backup options:NSDataWritingAtomic error:nullptr]) {
            return @"write";
        }
    }
    return [bytes writeToFile:path options:NSDataWritingAtomic error:nullptr] ? @"" : @"write";
}

NSString* HandleSoraTool(NSDictionary* task, NSMutableArray* rows) {
    auto& sys = Core::System::GetInstance();
    u64 title = 0;
    if (!sys.IsPoweredOn() ||
        sys.GetAppLoader().ReadProgramId(title) != Loader::ResultStatus::Success ||
        !title || title != [task[@"title"] unsignedLongLongValue]) return @"session";
    NSString* action = task[@"action"];
    if ([action isEqual:@"load"] || [action isEqual:@"eject"]) return Tag(sys, task[@"path"]);
    if (auto room = Network::GetRoomMember().lock(); room && room->IsConnected()) return @"online";

    auto& engine = sys.CheatEngine();
    const auto live = engine.GetCheats();
    std::vector<Entry> cheats(live.begin(), live.end());
    if (![action isEqual:@"list"]) {
        auto index = [task[@"index"] unsignedIntegerValue];
        bool adding = [action isEqual:@"add"];
        bool deleting = [action isEqual:@"delete"];
        if (!adding && index >= cheats.size()) return @"session";
        if (deleting) {
            cheats.erase(cheats.begin() + index);
        } else {
            NSString* name = task[@"name"];
            NSString* code = task[@"code"];
            NSString* notes = task[@"notes"];
            auto entry = std::make_shared<Cheats::GatewayCheat>(name.UTF8String, code.UTF8String, notes.UTF8String);
            entry->SetEnabled([task[@"enabled"] boolValue]);
            if (adding) cheats.push_back(entry);
            else cheats[index] = entry;
        }
        // Persist atomically before making the change visible to CheatEngine.
        NSString* error = Persist(title, cheats);
        if (error.length) return error;
        if (deleting) engine.RemoveCheat(index);
        else if (adding) engine.AddCheat(Entry(cheats.back()));
        else engine.UpdateCheat(index, Entry(cheats[index]));
    }

    for (const auto& item : cheats) {
        NSString* name = [NSString stringWithUTF8String:item->GetName().c_str()];
        NSString* code = [NSString stringWithUTF8String:item->GetCode().c_str()];
        NSString* notes = [NSString stringWithUTF8String:item->GetComments().c_str()];
        if (!name || !code || !notes) return @"format";
        [rows addObject:@{@"name":name, @"code":code, @"notes":notes, @"enabled":@(item->IsEnabled())}];
    }
    return @"";
}
} // namespace

BOOL SoraToolsSubmit(NSDictionary<NSString*, id>* task) {
    std::lock_guard lock{queue_mutex};
    if (!running || request) return NO;
    request = [task copy];
    pending.store(true, std::memory_order_release);
    return YES;
}

void SoraToolsStart() {
    std::lock_guard lock{queue_mutex};
    running = true;
}

void SoraToolsPump() {
    if (!pending.load(std::memory_order_acquire)) return;
    NSDictionary* task;
    {
        std::lock_guard lock{queue_mutex};
        task = request;
        request = nil;
        pending.store(false, std::memory_order_release);
    }
    NSMutableArray* rows = [NSMutableArray array];
    try {
        NSString* error = HandleSoraTool(task, rows);
        Reply(task, error, rows);
    } catch (const std::exception&) {
        Reply(task, @"operation");
    }
}

void SoraToolsStop() {
    std::lock_guard lock{queue_mutex};
    running = false;
    if (request) Reply(request, @"session");
    request = nil;
    pending.store(false, std::memory_order_release);
}
