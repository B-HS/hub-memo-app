// Writes a store of made-up notes with the classes of Apple Notes itself, so that the tests read what this macOS really writes.
// It has no memos of anybody in it. docs/memory/app.md says what it is for.
// Build: clang -fobjc-arc -framework Foundation -framework CoreData notes-fixture.m -o notes-fixture
// Run it in a sandbox that cannot reach the notes of the user:
//   sandbox-exec -p '(version 1)(allow default)(deny network*)(deny file-read* file-write* (subpath "/Users/<name>/Library"))' ./notes-fixture <folder>
#import <CoreData/CoreData.h>
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <objc/message.h>
#import <sqlite3.h>

#define CALL(result, ...) ((result(*)(id, SEL, ##__VA_ARGS__))objc_msgSend)
#define NAME(text) NSSelectorFromString(@text)

static NSString *const framework = @"/System/Library/PrivateFrameworks/NotesShared.framework";
static NSManagedObjectContext *context;
static NSUUID *replica;
static NSURL *root;
static int count = 0;

static NSString *identifier(NSString *kind) { return [NSString stringWithFormat:@"%@-0000-4000-8000-%012d", kind, ++count]; }
static NSDate *day(int number) { return [NSDate dateWithTimeIntervalSince1970:1600000000 + number * 86400]; }

static NSManagedObject *make(NSString *entity, NSDictionary *values) {
    NSManagedObject *object = [NSEntityDescription insertNewObjectForEntityForName:entity inManagedObjectContext:context];
    [object setValuesForKeysWithDictionary:values];
    return object;
}

static id styled(int name, int indent, NSNumber *done, BOOL isQuote, int start) {
    id style = [CALL(id, unsigned short)(NSClassFromString(@"ICTTParagraphStyle"), NAME("paragraphStyleNamed:"), name) mutableCopy];
    if (indent) CALL(void, NSUInteger)(style, NAME("setIndent:"), indent);
    if (isQuote) CALL(void, NSUInteger)(style, NAME("setBlockQuoteLevel:"), 1);
    if (start) CALL(void, NSUInteger)(style, NAME("setStartingItemNumber:"), start);
    if (done) CALL(void, id)(style, NAME("setTodo:"), CALL(id, id, BOOL)([NSClassFromString(@"ICTTTodo") alloc], NAME("initWithIdentifier:done:"), [NSUUID UUID], done.boolValue));
    return style;
}

@interface Writer : NSObject
@property NSMutableAttributedString *text;
@end
@implementation Writer
- (instancetype)init { self = [super init]; _text = [NSMutableAttributedString new]; return self; }
- (void)add:(NSString *)letters style:(id)style with:(NSDictionary *)more {
    NSMutableDictionary *all = [@{@"TTStyle": style} mutableCopy];
    [all addEntriesFromDictionary:more];
    [_text appendAttributedString:[[NSAttributedString alloc] initWithString:letters attributes:all]];
}
- (void)add:(NSString *)letters with:(NSDictionary *)more { [self add:letters style:styled(3, 0, nil, NO, 0) with:more]; }
- (void)put:(NSManagedObject *)object style:(id)style {
    id mark = [NSClassFromString(@"ICTTAttachment") new];
    CALL(void, id)(mark, NAME("setAttachmentIdentifier:"), [object valueForKey:@"identifier"]);
    CALL(void, id)(mark, NAME("setAttachmentUTI:"), [object valueForKey:@"typeUTI"]);
    [self add:@"\uFFFC" style:style with:@{@"NSAttachment": mark}];
}
- (void)put:(NSManagedObject *)object { [self put:object style:styled(3, 0, nil, NO, 0)]; }
- (NSData *)data {
    id document = CALL(id, id, id)([NSClassFromString(@"ICTTMergeableStringVersionedDocument") alloc], NAME("initWithData:replicaID:"), nil, replica);
    CALL(void, id, NSUInteger)(CALL(id)(document, NAME("mergeableString")), NAME("insertAttributedString:atIndex:"), _text, 0);
    return CALL(id)(document, NAME("serialize"));
}
@end

static NSManagedObject *note(NSManagedObject *folder, NSString *title, int number, NSDictionary *more) {
    NSMutableDictionary *values = [@{@"identifier": identifier(@"A0000000"), @"title": title, @"folder": folder, @"account": [folder valueForKey:@"account"],
                                     @"creationDate": day(number), @"modificationDate": day(number + 1)} mutableCopy];
    [values addEntriesFromDictionary:more];
    return make(@"ICNote", values);
}

static void store(NSManagedObject *note, NSData *data) { make(@"ICNoteData", @{@"note": note, @"data": data}); }

static NSManagedObject *attachment(NSManagedObject *note, NSString *type, NSDictionary *more) {
    NSMutableDictionary *values = [@{@"identifier": identifier(@"B0000000"), @"typeUTI": type, @"note": note, @"account": [note valueForKey:@"account"],
                                     @"creationDate": day(1), @"modificationDate": day(1)} mutableCopy];
    [values addEntriesFromDictionary:more];
    return make(@"ICAttachment", values);
}

static void save(NSData *data, NSString *path) {
    NSURL *url = [root URLByAppendingPathComponent:path];
    [NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    [data writeToURL:url atomically:YES];
}

static NSString *account(NSManagedObject *object) { return [NSString stringWithFormat:@"Accounts/%@", [object valueForKeyPath:@"account.identifier"]]; }

static NSManagedObject *media(NSManagedObject *note, NSString *type, NSString *name, NSString *generation, NSData *data, NSDictionary *more) {
    NSManagedObject *object = attachment(note, type, more);
    NSMutableDictionary *values = [@{@"identifier": identifier(@"C0000000"), @"filename": name, @"account": [note valueForKey:@"account"], @"attachment": object} mutableCopy];
    if (generation) values[@"generation"] = generation;
    NSManagedObject *file = make(@"ICMedia", values);
    NSString *folder = [NSString stringWithFormat:@"%@/Media/%@", account(note), values[@"identifier"]];
    if (data) save(data, generation ? [NSString stringWithFormat:@"%@/%@/%@", folder, generation, name] : [NSString stringWithFormat:@"%@/%@", folder, name]);
    (void)file;
    return object;
}

static NSManagedObject *inserted(NSManagedObject *note, NSString *type, NSString *text, NSString *token) {
    NSMutableDictionary *values = [@{@"identifier": identifier(@"D0000000"), @"note": note, @"account": [note valueForKey:@"account"],
                                     @"typeUTI": [@"com.apple.notes.inlinetextattachment." stringByAppendingString:type]} mutableCopy];
    if (text) values[@"altText"] = text;
    if (token) values[@"tokenContentIdentifier"] = token;
    return make(@"ICInlineAttachment", values);
}

static NSData *table(void) {
    id document = CALL(id, NSUInteger, NSUInteger, id)([NSClassFromString(@"ICTableVersionedDocument") alloc], NAME("initWithColumnCount:rowCount:replicaID:"), 2, 2, replica);
    id table = CALL(id)(document, NAME("table"));
    NSArray *cells = @[@"값", @"이름", @"1|2", @"사과"];
    for (int index = 0; index < 4; index++) {
        NSMutableDictionary *values = [@{@"TTStyle": styled(3, 0, nil, NO, 0)} mutableCopy];
        if (index == 3) values[@"TTHints"] = @1;
        CALL(void, id, NSUInteger, NSUInteger)(table, NAME("setAttributedString:columnIndex:rowIndex:"), [[NSAttributedString alloc] initWithString:cells[index] attributes:values], index % 2, index / 2);
    }
    CALL(void, NSUInteger, NSUInteger)(table, NAME("moveColumnAtIndex:toIndex:"), 0, 1);
    CALL(id, NSUInteger)(table, NAME("insertRowAtIndex:"), 1);
    CALL(id, NSUInteger)(table, NAME("insertRowAtIndex:"), 0);
    CALL(void, NSUInteger)(table, NAME("removeRowAtIndex:"), 0);
    return CALL(id)(document, NAME("serialize"));
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 2 || !dlopen([framework stringByAppendingString:@"/NotesShared"].UTF8String, RTLD_LAZY)) return 1;
        // The application does this when it starts. Without it the tables do not say that they are tables.
        for (NSString *name in @[@"CRTable", @"ICTable"]) CALL(void)(NSClassFromString(name), NAME("registerWithICCRCoder"));
        root = [NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
        replica = [[NSUUID alloc] initWithUUIDString:@"E0000000-0000-4000-8000-000000000001"];
        [NSFileManager.defaultManager createDirectoryAtURL:root withIntermediateDirectories:YES attributes:nil error:nil];
        NSURL *file = [root URLByAppendingPathComponent:@"NoteStore.sqlite"];
        NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:[NSURL fileURLWithPath:[framework stringByAppendingString:@"/Versions/A/Resources/NoteData.mom"]]];
        NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
        NSError *error = nil;
        [coordinator addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:file options:@{NSSQLitePragmasOption: @{@"journal_mode": @"DELETE"}} error:&error];
        context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
        context.persistentStoreCoordinator = coordinator;

        NSManagedObject *cloud = make(@"ICAccount", @{@"identifier": @"F0000000-0000-4000-8000-000000000001", @"name": @"iCloud", @"accountType": @1});
        NSManagedObject *local = make(@"ICAccount", @{@"identifier": @"LocalAccount", @"name": @"나의 Mac", @"accountType": @3});
        NSManagedObject *(^folder)(NSManagedObject *, NSString *, NSString *, int, NSManagedObject *) = ^(NSManagedObject *owner, NSString *name, NSString *title, int type, NSManagedObject *parent) {
            NSMutableDictionary *values = [@{@"identifier": name ?: identifier(@"90000000"), @"title": title, @"folderType": @(type), @"account": owner, @"owner": owner} mutableCopy];
            if (parent) values[@"parent"] = parent;
            return make(@"ICFolder", values);
        };
        NSManagedObject *notes = folder(cloud, @"DefaultFolder-CloudKit", @"Notes", 0, nil);
        NSManagedObject *trash = folder(cloud, @"TrashFolder-CloudKit", @"Recently Deleted", 1, nil);
        NSManagedObject *trip = folder(cloud, nil, @"여행/출장", 0, nil);
        NSManagedObject *japan = folder(cloud, nil, @"일본", 0, trip);
        folder(cloud, nil, @"태그로 모은 것", 3, nil);
        NSManagedObject *own = folder(local, @"DefaultFolder-LocalAccount", @"Notes", 0, nil);

        NSManagedObject *all = note(notes, @"모든 모양", 1, @{@"isPinned": @YES});
        NSManagedObject *second = note(japan, @"교토", 3, @{});
        Writer *text = [Writer new];
        [text add:@"모든 모양 😀\n" style:styled(0, 0, nil, NO, 0) with:@{}];
        [text add:@"보통 " with:@{}];
        [text add:@"굵게" with:@{@"TTHints": @1}]; [text add:@" " with:@{}];
        [text add:@"기울임" with:@{@"TTHints": @2}]; [text add:@" " with:@{}];
        [text add:@"밑줄" with:@{@"TTUnderline": @1}]; [text add:@" " with:@{}];
        [text add:@"취소선" with:@{@"TTStrikethrough": @1}]; [text add:@" " with:@{}];
        [text add:@"형광" with:@{@"TTEmphasis": @2}]; [text add:@" " with:@{}];
        [text add:@"링크" with:@{@"NSLink": [NSURL URLWithString:@"https://example.com/a?b=c"]}];
        [text add:@"\n\n" with:@{}];
        [text add:@"머리\n" style:styled(1, 0, nil, NO, 0) with:@{@"TTHints": @1}];
        [text add:@"작은 머리\n" style:styled(2, 0, nil, NO, 0) with:@{}];
        [text add:@"점\n" style:styled(100, 0, nil, NO, 0) with:@{}];
        [text add:@"안쪽 줄\n" style:styled(101, 1, nil, NO, 0) with:@{}];
        [text add:@"다시 점\n" style:styled(100, 0, nil, NO, 0) with:@{}];
        [text add:@"셋부터\n" style:styled(102, 0, nil, NO, 3) with:@{}];
        [text add:@"넷\n" style:styled(102, 0, nil, NO, 0) with:@{}];
        [text add:@"한 일\n" style:styled(103, 0, @YES, NO, 0) with:@{}];
        [text add:@"할 일\n" style:styled(103, 0, @NO, NO, 0) with:@{}];
        [text add:@"인용 첫 줄\n인용 둘째 줄\n" style:styled(3, 0, nil, YES, 0) with:@{}];
        [text add:@"let a = 1\n\nlet b = 2\n" style:styled(4, 0, nil, NO, 0) with:@{}];
        [text add:@"한 문단의\u2028두 줄\n" with:@{}];
        [text put:inserted(all, @"dividerline", @"---", @"com.apple.notes.inlinetextattachment.dividerline")];
        [text add:@"\n태그 " with:@{}];
        [text put:inserted(all, @"hashtag", @"#여행", @"여행")];
        [text add:@" 사람 " with:@{}];
        [text put:inserted(all, @"mention", @"@가나", @"_user")];
        [text add:@" 메모 " with:@{}];
        [text put:inserted(all, @"link", @"교토", [@"applenotes:note/" stringByAppendingString:[second valueForKey:@"identifier"]])];
        [text add:@"\n" with:@{}];
        NSManagedObject *grid = attachment(all, @"com.apple.notes.table", @{@"mergeableData": table()});
        [text put:grid];
        [text add:@"\n끝" with:@{}];
        store(all, text.data);

        NSData *png = [[NSData alloc] initWithBase64EncodedString:@"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==" options:0];
        NSData *pdf = [@"%PDF-1.4\n%%EOF\n" dataUsingEncoding:NSUTF8StringEncoding];
        text = [Writer new];
        [text add:@"교토\n" style:styled(0, 0, nil, NO, 0) with:@{}];
        [text add:@"사진 " with:@{}];
        [text put:media(second, @"public.png", @"은각사.png", @"1_GEN", png, @{})];
        [text add:@" 다음\n" with:@{}];
        [text put:media(second, @"com.adobe.pdf", @"표.pdf", nil, pdf, @{})];
        [text add:@"\n" with:@{}];
        [text put:media(second, @"public.html", @"쪽.html", @"1_GEN", [@"<p>쪽</p>" dataUsingEncoding:NSUTF8StringEncoding], @{})];
        [text add:@"\n" with:@{}];
        [text put:attachment(second, @"public.url", @{@"title": @"교토 여행", @"urlString": @"https://example.com/kyoto"})];
        [text add:@"\n" with:@{}];
        NSManagedObject *drawing = attachment(second, @"com.apple.paper", @{@"fallbackImageGeneration": @"1_GEN"});
        save(png, [NSString stringWithFormat:@"%@/FallbackImages/%@/1_GEN/FallbackImage.png", account(second), [drawing valueForKey:@"identifier"]]);
        [text put:drawing];
        [text add:@"\n" with:@{}];
        NSManagedObject *scan = attachment(second, @"com.apple.paper.doc.scan", @{@"fallbackPDFGeneration": @"1_GEN", @"title": @"영수증"});
        save(pdf, [NSString stringWithFormat:@"%@/FallbackPDFs/%@/1_GEN/FallbackPDF.pdf", account(second), [scan valueForKey:@"identifier"]]);
        [text put:scan];
        [text add:@"\n" with:@{}];
        NSManagedObject *gallery = attachment(second, @"com.apple.notes.gallery", @{@"title": @"옛 스캔"});
        NSMutableArray *sheets = [NSMutableArray new];
        for (NSString *name in @[@"둘째 장.png", @"첫 장.png"]) {
            NSMutableData *own = [png mutableCopy];
            [own appendData:[name dataUsingEncoding:NSUTF8StringEncoding]];
            [sheets addObject:media(second, @"public.png", name, @"1_GEN", own, @{@"parentAttachment": gallery})];
        }
        id pages = CALL(id, id)([NSClassFromString(@"ICAttachmentGalleryModel") alloc], NAME("initWithAttachment:"), gallery);
        CALL(void, id)(pages, NAME("addSubAttachment:"), sheets[1]);
        CALL(void, id)(pages, NAME("addSubAttachment:"), sheets[0]);
        CALL(void)(pages, NAME("writeMergeableData"));
        [text put:gallery];
        [text add:@"\n" with:@{}];
        NSManagedObject *recording = attachment(second, @"com.apple.m4a-audio", @{@"title": @"새로운 녹음"});
        media(second, @"com.apple.m4a-audio", @"Recording.m4a", @"1_GEN", [@"m4a" dataUsingEncoding:NSUTF8StringEncoding], @{@"parentAttachment": recording});
        [text put:recording];
        [text add:@"\n" with:@{}];
        [text put:media(second, @"public.jpeg", @"받지 않은 것.jpg", @"1_GEN", nil, @{})];
        [text add:@"\n문단 " with:@{}];
        [text put:inserted(second, @"link", @"머리", [NSString stringWithFormat:@"applenotes://showNote?identifier=%@&paragraphID=%@", [all valueForKey:@"identifier"], NSUUID.UUID.UUIDString])];
        store(second, text.data);

        text = [Writer new];
        [text add:@"우유\n" style:styled(103, 0, @YES, NO, 0) with:@{}];
        [text add:@"빵" style:styled(103, 0, @NO, NO, 0) with:@{}];
        store(note(own, @"우유", 5, @{}), text.data);

        Writer *(^plain)(NSString *) = ^(NSString *letters) { Writer *one = [Writer new]; [one add:letters with:@{}]; return one; };
        store(note(trip, @"일본", 10, @{}), plain(@"일본\n폴더와 이름이 같다").data);
        store(note(trash, @"버린 것", 6, @{}), plain(@"버린 것").data);
        store(note(notes, @"지우는 중", 7, @{@"markedForDeletion": @YES}), plain(@"지우는 중").data);
        store(note(notes, @"비밀", 8, @{@"isPasswordProtected": @YES}), [@"locked" dataUsingEncoding:NSUTF8StringEncoding]);
        make(@"ICNoteData", @{@"note": note(trip, @"아직 iCloud 에만", 9, @{@"needsInitialFetchFromCloud": @YES})});
        if (![context save:&error]) { NSLog(@"%@", error); return 1; }
        [coordinator removePersistentStore:coordinator.persistentStores.firstObject error:nil];
    }
    return 0;
}
