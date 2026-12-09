#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <string.h>

static int fail(const char *message) {
    fprintf(stderr, "%s\n", message);
    return 1;
}

static id get(id object, const char *name) {
    SEL selector = sel_registerName(name);
    if (![object respondsToSelector:selector]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(object, selector);
}

static NSString *uuidString(id objectID) {
    id uuid = get(objectID, "uuid");
    return [uuid isKindOfClass:NSUUID.class] ? [uuid UUIDString] : nil;
}

static NSNumber *flagValue(id reminder) {
    id context = get(reminder, "flaggedContext");
    SEL selector = sel_registerName("flagged");
    Method method = class_getInstanceMethod(object_getClass(context), selector);
    char encoding[8] = {0};
    if (!method) return nil;
    method_getReturnType(method, encoding, sizeof encoding);
    if (strcmp(encoding, @encode(long long)) != 0) return nil;
    long long flag = ((long long (*)(id, SEL))objc_msgSend)(context, selector);
    if (flag != 0 && flag != 1) return nil;
    return flag == 1 ? @YES : @NO;
}

static NSArray<NSString *> *readMetadata(id reminder, BOOL links) {
    id context = get(reminder, links ? "attachmentContext" : "hashtagContext");
    id values = get(context, links ? "urlAttachments" : "hashtags");
    if (![values isKindOfClass:NSArray.class] && ![values isKindOfClass:NSSet.class]) return nil;
    NSMutableSet<NSString *> *result = [NSMutableSet set];
    for (id item in values) {
        id value = get(item, links ? "url" : "name");
        if (links) {
            if (![value isKindOfClass:NSURL.class]) return nil;
            NSURL *url = value;
            if (url.isFileURL || url.scheme.length == 0) continue;
            value = url.absoluteString;
        }
        if (![value isKindOfClass:NSString.class] || [value length] == 0) return nil;
        [result addObject:value];
    }
    return [result.allObjects sortedArrayUsingSelector:@selector(compare:)];
}

static NSArray<NSDictionary *> *readFileAttachments(id reminder) {
    id context = get(reminder, "attachmentContext");
    id values = get(context, "attachments");
    Class fileClass = NSClassFromString(@"REMFileAttachment");
    Class imageClass = NSClassFromString(@"REMImageAttachment");
    if (!fileClass || !imageClass ||
        (![values isKindOfClass:NSArray.class] && ![values isKindOfClass:NSSet.class])) return nil;

    NSMutableArray<NSDictionary *> *result = [NSMutableArray array];
    for (id attachment in values) {
        if (![attachment isKindOfClass:fileClass]) continue;
        id url = get(attachment, "fileURL");
        NSString *name = [url isKindOfClass:NSURL.class] && [url isFileURL] ? [url lastPathComponent] : nil;
        id uti = get(attachment, "uti");
        [result addObject:@{
            @"kind": [attachment isKindOfClass:imageClass] ? @"image" : @"file",
            @"fileName": name.length ? name : (id)NSNull.null,
            @"uti": [uti isKindOfClass:NSString.class] && [uti length] ? uti : (id)NSNull.null
        }];
    }
    return result;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        BOOL metadata = argc > 1 && strcmp(argv[1], "--metadata") == 0;
        int listIndex = metadata ? 2 : 1;
        if (argc <= listIndex || argc > listIndex + 1001) return fail("Expected a list UUID and up to 1000 reminder UUIDs.");
        NSUUID *listUUID = [[NSUUID alloc] initWithUUIDString:[NSString stringWithUTF8String:argv[listIndex]]];
        if (!listUUID) return fail("Invalid list UUID.");
        NSMutableOrderedSet<NSString *> *expected = [NSMutableOrderedSet orderedSet];
        for (int i = listIndex + 1; i < argc; i++) {
            NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:[NSString stringWithUTF8String:argv[i]]];
            if (!uuid || [expected containsObject:uuid.UUIDString]) {
                return fail("Invalid or duplicate reminder UUID.");
            }
            [expected addObject:uuid.UUIDString];
        }

        dlopen("/System/Library/PrivateFrameworks/ReminderKit.framework/ReminderKit", RTLD_NOW);
        dlopen("/System/Library/PrivateFrameworks/ReminderKitInternal.framework/ReminderKitInternal", RTLD_NOW);
        Class objectIDClass = NSClassFromString(@"REMObjectID");
        id store = [NSClassFromString(@"REMStore") new];
        SEL make = sel_registerName("objectIDWithUUID:entityName:");
        SEL fetch = sel_registerName("fetchRemindersForEventKitBridgingWithListIDs:error:");
        if (![objectIDClass respondsToSelector:make] || ![store respondsToSelector:fetch]) {
            return fail("ReminderKit list snapshot is unavailable.");
        }
        id listObjectID = ((id (*)(id, SEL, id, id))objc_msgSend)(objectIDClass, make, listUUID, @"REMCDList");
        if (!listObjectID) return fail("ReminderKit could not resolve the list object ID.");
        NSError *error = nil;
        id result = ((id (*)(id, SEL, id, NSError **))objc_msgSend)(store, fetch, @[listObjectID], &error);
        if (error || ![result isKindOfClass:NSArray.class]) return fail("ReminderKit list fetch failed.");

        NSMutableSet<NSString *> *seen = [NSMutableSet set];
        NSMutableDictionary<NSString *, NSDictionary *> *rows = [NSMutableDictionary dictionary];
        for (id reminder in (NSArray *)result) {
            NSString *identifier = uuidString(get(reminder, "objectID"));
            NSString *actualListID = uuidString(get(reminder, "listID"));
            if (!identifier || [seen containsObject:identifier] || ![actualListID isEqual:listUUID.UUIDString]) {
                return fail("ReminderKit returned a missing ID, duplicate ID, or wrong list.");
            }
            [seen addObject:identifier];
            if (![reminder respondsToSelector:sel_registerName("parentReminderID")]) {
                return fail("ReminderKit parent data is unavailable.");
            }
            id parentObjectID = get(reminder, "parentReminderID");
            NSString *parentID = uuidString(parentObjectID);
            if (parentObjectID && !parentID) return fail("ReminderKit returned an invalid parent ID.");
            BOOL included = [expected containsObject:identifier];
            BOOL parentIncluded = parentID && [expected containsObject:parentID];
            if (parentID && included != parentIncluded) {
                return fail("ReminderKit snapshot contains an unknown parent or child.");
            }
            if (!included) continue;
            NSNumber *flagged = flagValue(reminder);
            if (!flagged) return fail("ReminderKit flag data is unavailable.");
            NSMutableDictionary *row = [@{@"id": identifier, @"listID": actualListID,
                                          @"parentID": parentID ?: (id)NSNull.null, @"flagged": flagged} mutableCopy];
            if (metadata) {
                row[@"fileAttachments"] = readFileAttachments(reminder) ?: (id)NSNull.null;
                row[@"tags"] = readMetadata(reminder, NO) ?: (id)NSNull.null;
                row[@"urlAttachments"] = readMetadata(reminder, YES) ?: (id)NSNull.null;
            }
            rows[identifier] = row;
        }

        if (rows.count != expected.count) return fail("ReminderKit snapshot is missing an expected reminder.");
        NSMutableArray<NSDictionary *> *output = [NSMutableArray arrayWithCapacity:expected.count];
        for (NSString *identifier in expected) {
            id ancestor = rows[identifier][@"parentID"];
            NSUInteger depth = 0;
            while (ancestor != NSNull.null) {
                if (++depth >= rows.count) return fail("ReminderKit parent chain contains a cycle.");
                ancestor = rows[ancestor][@"parentID"];
            }
            [output addObject:rows[identifier]];
        }
        NSData *json = [NSJSONSerialization dataWithJSONObject:output options:0 error:NULL];
        if (!json || fwrite(json.bytes, 1, json.length, stdout) != json.length || fputc('\n', stdout) == EOF) {
            return fail("Could not write the ReminderKit snapshot.");
        }
        return 0;
    }
}
