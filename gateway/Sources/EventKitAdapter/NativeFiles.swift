import Darwin
import Foundation

enum NativeFiles {
    enum Failure: Error { case invalid, denied, unavailable, changed, tooLarge, needsDownload }
    static let maxBytes = 48 * 1024
    static let maxScan = 128
    static let dataless: UInt32 = 0x40000000
    struct Request: Decodable {
        let operation: String
        let requestID: String
        let folder: String?
        let alias: String
        let path: String?
        let query: String?
    }
    struct Reply: Encodable {
        var status: String
        var name: String? = nil
        var bytes: Int64? = nil
        var mtime_ns: Int64? = nil
        var residency: String? = nil
        var text: String? = nil
        var names: [String]? = nil
        var truncated: Bool? = nil
        var paths: [String]? = nil
        var reasons: [String]? = nil
        var inspected: Int? = nil
        var roots: [String: SearchRoot]? = nil
    }
    struct SearchRoot: Codable {
        let paths: [String]
        let reasons: [String]
        let inspected: Int
        let truncated: Bool
    }
    static let subtreeDeny: Set<String> = ["library","keychains","secrets","credentials","config","configuration","system","private","volumes","etc","proc","dev","ssh","gnupg","runtime","env","node_modules","vendor","backups"]
    static func segment(_ s: String) throws -> String {
        let v = s.precomposedStringWithCompatibilityMapping.lowercased()
        guard !s.isEmpty, s.utf8.count <= 255, !v.hasPrefix("."),
          !v.contains("/"), !v.contains("\\"), !subtreeDeny.contains(v),
          !v.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
          v.range(of: "token|secret|password|credential|private.?key|keychain|id_(rsa|ed25519)|[.](pem|pfx|p12|key|kdbx|mobileprovision|app|bundle|framework|photoslibrary|photolibrary|musiclibrary|imovielibrary|fcpbundle|sparsebundle|backupbundle|sparseimage|xcodeproj|xcworkspace|pkg|plugin)$", options: .regularExpression) == nil
        else { throw Failure.denied }
        return s
    }
    static func relative(_ s: String) throws -> [String] {
        guard s.utf8.count <= 1024 else { throw Failure.invalid }
        let parts = s.components(separatedBy: "/")
        guard parts.count <= 8 else { throw Failure.invalid }
        return try parts.map(segment)
    }
    static let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC
    static let contentFlags = O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC
    static func openDir(_ parents: [String], base: Int32? = nil, device: dev_t? = nil) throws -> Int32 {
        var fd = base.map(dup) ?? open("/", directoryFlags)
        guard fd >= 0 else { throw Failure.unavailable }
        do {
            for p in parents {
                let next = openat(fd, p, directoryFlags)
                guard next >= 0 else { throw Failure.denied }
                close(fd); fd = next
                if let device {
                    var st = stat()
                    guard fstat(fd, &st) == 0, st.st_uid == getuid(), st.st_dev == device,
                      st.st_mode & 0o022 == 0 else { throw Failure.denied }
                }
            }
            return fd
        } catch { close(fd); throw error }
    }
    static func info(_ d: Int32, _ name: String) throws -> stat {
        var s = stat()
        guard fstatat(d, name, &s, AT_SYMLINK_NOFOLLOW) == 0 else { throw Failure.unavailable }
        return s
    }
    static func object(_ s: stat, _ device: dev_t) throws {
        guard s.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), s.st_dev == device,
          s.st_nlink == 1, s.st_uid == getuid() else { throw Failure.denied }
    }
    static func match(_ a: stat, _ b: stat) -> Bool { a.st_ino == b.st_ino && a.st_dev == b.st_dev }
    static func unchanged(_ a: stat, _ b: stat) -> Bool {
        match(a,b) && a.st_size == b.st_size && a.st_ctimespec.tv_sec == b.st_ctimespec.tv_sec
          && a.st_ctimespec.tv_nsec == b.st_ctimespec.tv_nsec
    }
    static func modeOff<T>(_ body: () throws -> T) throws -> T {
        let old = getiopolicy_np(3, 1)
        guard old >= 0, setiopolicy_np(3, 1, 1) == 0 else { throw Failure.unavailable }
        defer { _ = setiopolicy_np(3, 1, old) }
        return try body()
    }
    static func trustedRoot(_ configured: String, home: String) throws -> [String] {
        guard configured.hasPrefix(home + "/"), configured.utf8.count <= 2048 else { throw Failure.denied }
        let all = configured.dropFirst().components(separatedBy: "/")
        guard !all.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { throw Failure.denied }
        var leaf = configured.dropFirst(home.count+1).components(separatedBy: "/")
        if Array(leaf.prefix(3)) == ["Library","Mobile Documents","com~apple~CloudDocs"] { leaf.removeFirst(3) }
        guard !leaf.isEmpty || configured == home + "/Library/Mobile Documents/com~apple~CloudDocs" else { throw Failure.denied }
        _ = try leaf.map(segment)
        return all
    }
    struct SearchBudget {
        let entries: Int
        let directories: Int
        let depth: Int
        let hits: Int
        let milliseconds: UInt64
        static let standard = SearchBudget(entries: 4096, directories: 128, depth: 7, hits: 80, milliseconds: 1500)
    }
    static func fold(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping.folding(options:[.caseInsensitive,.diacriticInsensitive,.widthInsensitive],
                                                           locale:Locale(identifier:"en_US_POSIX"))
    }
    static func recursive(root: Int32, rootDevice: dev_t, folder: [String], needle: String, budget: SearchBudget) throws -> Reply {
        let deadline=DispatchTime.now().uptimeNanoseconds + budget.milliseconds * 1_000_000
        var pending=[[String]]([folder]), cursor=0, inspected=0, matched=[String]()
        var dirs=0, reasons=Set<String>()
        let wanted=fold(try segment(needle))
        guard !wanted.isEmpty else { throw Failure.invalid }
        while cursor<pending.count {
            if DispatchTime.now().uptimeNanoseconds>=deadline { reasons.insert("time"); break }
            if dirs>=budget.directories { reasons.insert("directories"); break }
            if inspected>=budget.entries { reasons.insert("entries"); break }
            let parent=pending[cursor]; cursor+=1;dirs+=1
            do {
                let d=try openDir(parent,base:root,device:rootDevice);defer { close(d) }
                let copy=dup(d)
                guard copy>=0 else { throw Failure.unavailable }
                guard let stream=fdopendir(copy) else { close(copy); throw Failure.unavailable }
                defer { closedir(stream) }
                var names=[String](), complete=true
                while true {
                    if DispatchTime.now().uptimeNanoseconds>=deadline { reasons.insert("time");complete=false;break }
                    errno=0
                    guard let element=readdir(stream) else {
                        if errno != 0 { throw Failure.unavailable };break
                    }
                    if inspected>=budget.entries { reasons.insert("entries");complete=false;break }
                    inspected+=1
                    let candidate=withUnsafeBytes(of:&element.pointee.d_name) { raw in
                        String(bytes:raw.prefix { $0 != 0 },encoding:.utf8)
                    }
                    if let candidate, (try? segment(candidate)) != nil { names.append(candidate) }
                }
                // Keep sorted results already gathered when entry cap bites; partial
                // explicitly means the unvisited subset has no ordering guarantee.
                if !complete && reasons.contains("time") { break }
                var local=[String](), childDirectories=[[String]]()
                for n in names.sorted() {
                    if DispatchTime.now().uptimeNanoseconds>=deadline { reasons.insert("time");break }
                    guard let st=try? info(d,n) else { reasons.insert("changed");continue }
                    let typ=st.st_mode & mode_t(S_IFMT), relative=parent+[n]
                    let path=relative.joined(separator:"/")
                    if path.utf8.count>1024 { reasons.insert("path_length"); continue }
                    if typ==mode_t(S_IFDIR) {
                        guard st.st_uid==getuid(), st.st_dev==rootDevice, st.st_mode&0o022==0 else { continue }
                        if st.st_flags&dataless != 0 { reasons.insert("cloud_directory");continue }
                        if relative.count>budget.depth { reasons.insert("depth");continue }
                        if fold(n).contains(wanted) {
                            if matched.count+local.count>=budget.hits { reasons.insert("results");break }
                            local.append(path + "/")
                        }
                        childDirectories.append(relative)
                    } else if (try? object(st,rootDevice)) != nil && fold(n).contains(wanted) {
                        if matched.count+local.count>=budget.hits { reasons.insert("results");break }
                        local.append(path)
                    }
                }
                let current=try openDir(parent,base:root,device:rootDevice);defer { close(current) }
                var a=stat(),b=stat()
                guard fstat(d,&a)==0,fstat(current,&b)==0,match(a,b) else { throw Failure.changed }
                matched+=local
                pending+=childDirectories
                if reasons.contains("results") || reasons.contains("time") { break }
            } catch {
                reasons.insert("inaccessible_or_changed")
            }
        }
        return Reply(status:"ok",truncated:!reasons.isEmpty,paths:matched.sorted(),reasons:reasons.sorted(),inspected:inspected)
    }
    static func execute(_ r: Request, roots: [String:String], home: String, budget:SearchBudget = .standard) throws -> Reply {
        if r.operation=="file_search_all" {
            guard r.alias=="all", r.folder==nil, r.path==nil, let query=r.query else { throw Failure.invalid }
            _ = try segment(query)
            guard !roots.isEmpty else { throw Failure.denied }
            var result=[String:SearchRoot]()
            let per=SearchBudget(entries:512,directories:16,depth:7,hits:10,milliseconds:180)
            for a in roots.keys.sorted() {
                let scoped=Request(operation:"file_search",requestID:r.requestID,folder:nil,alias:a,path:nil,query:query)
                if let reply=try? execute(scoped,roots:roots,home:home,budget:per),
                   let paths=reply.paths,let reasons=reply.reasons,let inspected=reply.inspected {
                    result[a]=SearchRoot(paths:paths,reasons:reasons,inspected:inspected,truncated:!reasons.isEmpty)
                } else {
                    result[a]=SearchRoot(paths:[],reasons:["inaccessible_or_changed"],inspected:0,truncated:true)
                }
            }
            return Reply(status:"ok",truncated:result.values.contains(where:{$0.truncated}),roots:result)
        }
        guard roots.count <= 8, r.alias.range(of: "^[a-z][a-z0-9_-]{0,31}$", options: .regularExpression) != nil,
          let selected = roots[r.alias] else { throw Failure.denied }
        let rootPath = try trustedRoot(selected, home: home)
        return try modeOff {
            let root = try openDir(rootPath); defer { close(root) }
            var rootStat = stat()
            guard fstat(root,&rootStat) == 0, rootStat.st_uid == getuid(), rootStat.st_mode & 0o022 == 0
            else { throw Failure.denied }
            let finding = r.operation == "file_find" || r.operation == "file_search"
            guard finding ? r.path == nil : r.folder == nil else { throw Failure.invalid }
            let leaf = try (finding ? r.folder : r.path).map(relative) ?? []
            guard finding || (!leaf.isEmpty && r.query == nil) else { throw Failure.invalid }
            let parentPath = finding ? leaf : Array(leaf.dropLast())
            let parent = try openDir(parentPath, base: root, device: rootStat.st_dev)
            defer { close(parent) }
            func stable() throws {
                let r2 = try openDir(rootPath); defer { close(r2) }
                let p2 = try openDir(parentPath,base:r2,device:rootStat.st_dev); defer { close(p2) }
                var rr=stat(), pp=stat(), op=stat()
                guard fstat(r2,&rr)==0, fstat(p2,&pp)==0, fstat(parent,&op)==0,
                  match(rootStat,rr), match(op,pp) else { throw Failure.changed }
            }
            try stable()
            if r.operation=="file_search" {
                guard parentPath.count <= 7, let query=r.query else { throw Failure.invalid }
                let reply=try recursive(root:root,rootDevice:rootStat.st_dev,folder:parentPath,needle:query,budget:budget)
                try stable()
                return reply
            }
            if finding {
                guard let q = r.query else { throw Failure.invalid }
                let query = try segment(q).precomposedStringWithCanonicalMapping.lowercased()
                let walk = dup(parent)
                guard walk >= 0 else { throw Failure.unavailable }
                guard let dir = fdopendir(walk) else { close(walk); throw Failure.unavailable }
                defer { closedir(dir) }
                var count=0, matches=[String](), truncated=false
                while true {
                    errno=0
                    guard let element = readdir(dir) else {
                        if errno != 0 { throw Failure.unavailable }; break
                    }
                    if count >= maxScan { truncated=true; break }
                    count += 1
                    let name = withUnsafeBytes(of: &element.pointee.d_name) { raw in
                        String(bytes: raw.prefix { $0 != 0 }, encoding: .utf8)
                    }
                    guard let name, (try? segment(name)) != nil,
                      name.precomposedStringWithCanonicalMapping.lowercased().contains(query),
                      let st=try? info(parent,name), (try? object(st,rootStat.st_dev)) != nil else { continue }
                    matches.append(name)
                }
                try stable()
                return Reply(status:"ok",names:matches.sorted(),truncated:truncated)
            }
            let name=leaf[leaf.count-1], before=try info(parent,name)
            try object(before,rootStat.st_dev)
            let cloud = before.st_flags & dataless != 0
            if r.operation == "file_metadata" {
                try stable()
                return Reply(status:"ok",name:name,bytes:before.st_size,mtime_ns:Int64(before.st_mtimespec.tv_sec)*1_000_000_000+Int64(before.st_mtimespec.tv_nsec),residency:cloud ? "cloud_only" : "materialized")
            }
            guard r.operation == "file_read_text" else { throw Failure.invalid }
            let extensionWhitelist:Set<String>=["txt","md","markdown","rst","csv","tsv","swift","py","js","ts","css","html","rs","go","c","h"]
            guard name.contains("."), let ext=name.split(separator:".").last?.lowercased(), extensionWhitelist.contains(ext)
              else { throw Failure.denied }
            guard !cloud else { throw Failure.needsDownload }
            guard before.st_mode & 0o111 == 0 else { throw Failure.denied }
            guard before.st_size >= 0, before.st_size <= maxBytes else { throw Failure.tooLarge }
            let fd=openat(parent,name,contentFlags)
            guard fd >= 0 else { throw Failure.denied }
            defer { close(fd) }
            var start=stat(), finish=stat()
            guard fstat(fd,&start) == 0 else { throw Failure.unavailable }
            try object(start,rootStat.st_dev)
            guard start.st_mode & 0o111 == 0, unchanged(start,before) else { throw Failure.changed }
            var payload=Data(), buffer=[UInt8](repeating:0,count:8192)
            while payload.count <= maxBytes {
                let room=min(buffer.count,maxBytes+1-payload.count)
                let n = buffer.withUnsafeMutableBytes { Darwin.read(fd,$0.baseAddress,room) }
                guard n >= 0 else { throw Failure.unavailable }
                if n == 0 { break }; payload.append(contentsOf: buffer.prefix(n))
            }
            guard fstat(fd,&finish) == 0, unchanged(finish,start), payload.count == start.st_size,
              payload.count <= maxBytes, unchanged(try info(parent,name),start) else { throw Failure.changed }
            try stable()
            guard let text=String(data:payload,encoding:.utf8), !text.unicodeScalars.contains(where: { $0.value < 32 && ![9,10,13].contains($0.value) }),
              text.range(of:#"-----BEGIN [A-Z ]*PRIVATE KEY-----|(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-[A-Za-z0-9_-]{18,}|AKIA[A-Z0-9]{16}|EAA[A-Za-z0-9]{45,})|(?:api[_ -]?key|(?:access|refresh|auth)[_ -]?token|password|client[_ -]?secret|authorization)["']?\s*[:=]\s*["']?[^\s"']{6,}"#,options:[.regularExpression,.caseInsensitive]) == nil
            else { throw Failure.denied }
            return Reply(status:"ok",name:name,bytes:start.st_size,text:text)
        }
    }

    static func run() {
        let data = (try? FileHandle.standardInput.read(upToCount: 4097)) ?? Data()
        let bundle = Bundle.main.bundleURL
        let runtime = bundle.deletingLastPathComponent()
        guard bundle.lastPathComponent == "DotsGateway.app",
              runtime.lastPathComponent == "gateway" || runtime.lastPathComponent == ".runtime"
        else {
            let envelope: [String: Any] = ["requestID": NSNull(), "status": "rejected", "error": "not_in_approved_scope"]
            if let bytes = try? JSONSerialization.data(withJSONObject: envelope) {
                FileHandle.standardOutput.write(bytes + Data([10]))
            }
            return
        }
        let envelope = handle(data: data, runtime: runtime)
        if let bytes = try? JSONSerialization.data(withJSONObject: envelope) {
            FileHandle.standardOutput.write(bytes + Data([10]))
        }
    }

    static func handle(data: Data, runtime: URL) -> [String: Any] {
        var requestID: String?
        let reply: Reply
        do {
            guard data.count<=4096, let raw=try JSONSerialization.jsonObject(with:data) as? [String:Any],
              Set(raw.keys).isSubset(of:["requestID","operation","alias","path","query","folder"]),
              let id=raw["requestID"] as? String, let uuid=UUID(uuidString:id), uuid.uuidString.lowercased()==id,
              id[id.index(id.startIndex,offsetBy:14)]=="4" else { throw Failure.invalid }
            requestID=id
            let command=try JSONDecoder().decode(Request.self,from:data)
            let home=FileManager.default.homeDirectoryForCurrentUser.path
            let config=runtime.appendingPathComponent("file-aliases.json").path
            func configuration() throws -> [String:String] { try modeOff { () throws -> [String:String] in
                let parts=config.dropFirst().components(separatedBy:"/")
                let parent=try openDir(Array(parts.dropLast())); defer { close(parent) }
                let fd=openat(parent,parts.last!,contentFlags)
                if fd<0 && errno==ENOENT { return [:] }
                guard fd>=0 else { throw Failure.denied }; defer { close(fd) }
                var st=stat(), dir=stat()
                guard fstat(fd,&st)==0, fstat(parent,&dir)==0,
                  dir.st_uid==getuid(), dir.st_mode & 0o077==0 else { throw Failure.denied }
                try object(st,dir.st_dev)
                guard st.st_mode & 0o777==0o600, st.st_size>0, st.st_size<=8192,
                  st.st_flags & dataless==0 else { throw Failure.denied }
                let handle=FileHandle(fileDescriptor:fd,closeOnDealloc:false)
                let data=try handle.read(upToCount:8193) ?? Data()
                guard data.count==st.st_size else { throw Failure.changed }
                return try JSONDecoder().decode([String:String].self,from:data)
            }
            }
            let roots=try configuration()
            let fixed = ["documents":home+"/Documents","desktop":home+"/Desktop","downloads":home+"/Downloads",
                "pictures":home+"/Pictures","music":home+"/Music","movies":home+"/Movies",
                "developer":home+"/Developer","icloud":home+"/Library/Mobile Documents/com~apple~CloudDocs"]
            guard roots.allSatisfy({ fixed[$0.key] == $0.value }) else { throw Failure.denied }
            let result=try execute(command,roots:roots,home:home)
            guard try configuration()==roots else { throw Failure.changed }
            reply=result
        } catch Failure.needsDownload { reply=Reply(status:"download_required") }
          catch Failure.tooLarge { reply=Reply(status:"too_large") }
          catch Failure.denied { reply=Reply(status:"not_in_approved_scope") }
          catch { reply=Reply(status:"local_read_unavailable") }
        var envelope:[String:Any]=["requestID":requestID as Any? ?? NSNull()]
        if reply.status == "ok" {
            envelope["status"]="read"
            if let text=reply.text { envelope["data"]=text }
            else if let roots=reply.roots, let raw=try? JSONEncoder().encode(roots),
                    let obj=try? JSONSerialization.jsonObject(with:raw) {
                envelope["data"]=["roots":obj,"truncated":reply.truncated ?? true]
            }
            else if let paths=reply.paths { envelope["data"]=["paths":paths,"truncated":reply.truncated ?? true,"reasons":reply.reasons ?? [],"inspected":reply.inspected ?? 0] as [String:Any] }
            else if let names=reply.names { envelope["data"]=["names":names,"truncated":reply.truncated ?? false] as [String:Any] }
            else if let name=reply.name, let size=reply.bytes, let modified=reply.mtime_ns, let residency=reply.residency {
                envelope["data"]=["name":name,"bytes":size,"mtime_ns":modified,"residency":residency] as [String:Any]
            }
        } else {
            envelope["status"]=reply.status=="not_in_approved_scope" ? "rejected":"unavailable"
            envelope["error"]=reply.status
        }
        return envelope
    }
}
