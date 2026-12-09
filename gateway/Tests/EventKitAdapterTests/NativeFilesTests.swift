import XCTest
import Foundation
@testable import EventKitAdapter

final class NativeFilesTests: XCTestCase {
    func testScopedOperations() throws {
        let fm=FileManager.default
        let home="/private/tmp/alya-files-fixture-"+UUID().uuidString
        let root=home+"/Documents"
        defer { try? fm.removeItem(atPath:home) }
        try fm.createDirectory(atPath:root,withIntermediateDirectories:true,
                               attributes:[.posixPermissions:0o700])
        let ok=root+"/Note.txt", secret=root+"/sample.txt"
        try Data("safe".utf8).write(to:URL(fileURLWithPath:ok))
        try Data("access_token = sample-12345678".utf8).write(to:URL(fileURLWithPath:secret))
        try fm.createSymbolicLink(atPath:root+"/other.txt",withDestinationPath:ok)
        let roots=["documents":root]
        func req(_ op:String,_ p:String?=nil,_ q:String?=nil)->NativeFiles.Request {
            .init(operation:op,requestID:UUID().uuidString.lowercased(),folder:nil,alias:"documents",path:p,query:q)
        }
        XCTAssertEqual(try NativeFiles.execute(req("file_read_text","Note.txt"),roots:roots,home:home).text,"safe")
        XCTAssertEqual(try NativeFiles.execute(req("file_metadata","Note.txt"),roots:roots,home:home).bytes,4)
        XCTAssertEqual(try NativeFiles.execute(req("file_find",nil,"txt"),roots:roots,home:home).names,["Note.txt","sample.txt"])
        for p in ["other.txt","../Note.txt","sample.txt",".env","App.app/Info"] {
            XCTAssertThrowsError(try NativeFiles.execute(req("file_read_text",p),roots:roots,home:home))
        }
        XCTAssertThrowsError(try NativeFiles.execute(req("file_read_text","Note.txt"),roots:[:],home:home))
    }
}

extension NativeFilesTests {
    func testRecursiveUnicodeOrderAndExcludedSubtrees() throws {
        let fm=FileManager.default, home="/private/tmp/alya-recursive-test-"+UUID().uuidString
        let root=home+"/Documents"
        defer { try? fm.removeItem(atPath:home) }
        let segments=["B/sub","A","Credentials","B/Sample.app","B/sub/edge"]
        for part in segments { try fm.createDirectory(atPath:root+"/"+part,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700]) }
        for file in ["A/CAFÉ.txt","B/sub/Café.txt","Credentials/Cafe.txt","B/Sample.app/Cafe.txt","B/sub/edge/Cafe.txt"] {
            try Data("not read".utf8).write(to:URL(fileURLWithPath:root+"/"+file))
        }
        try fm.createSymbolicLink(atPath:root+"/Somewhere",withDestinationPath:root+"/A")
        let request=NativeFiles.Request(operation:"file_search",requestID:UUID().uuidString.lowercased(),folder:nil,alias:"documents",path:nil,query:"cafe")
        let roots=["documents":root]
        let result=try NativeFiles.execute(request,roots:roots,home:home)
        XCTAssertEqual(result.paths,["A/CAFÉ.txt","B/sub/Café.txt","B/sub/edge/Cafe.txt"])
        XCTAssertEqual(result.truncated,false)
        let limited = NativeFiles.SearchBudget(entries:1024,directories:20,depth:1,hits:20,milliseconds:2000)
        let partial = try NativeFiles.execute(request,roots:roots,home:home,budget:limited)
        XCTAssertEqual(partial.paths,["A/CAFÉ.txt"])
        XCTAssertEqual(partial.reasons,["depth"])
        let cut = NativeFiles.SearchBudget(entries:2,directories:20,depth:7,hits:20,milliseconds:2000)
        let cutoff = try NativeFiles.execute(request,roots:roots,home:home,budget:cut)
        XCTAssertEqual(cutoff.paths,[])
        XCTAssertEqual(cutoff.reasons,["entries"])
        XCTAssertEqual(cutoff.inspected,2)
    }
    func testGlobalQuotasAndAvailabilitySeparate() throws {
        let fm=FileManager.default, home="/private/tmp/alya-recursive-all-"+UUID().uuidString
        let first=home+"/Documents", second=home+"/Desktop"
        defer { try? fm.removeItem(atPath:home) }
        for root in [first,second] {try fm.createDirectory(atPath:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])}
        for n in 0..<15 {try Data().write(to:URL(fileURLWithPath:first+"/memo"+String(n)+".txt"))}
        try Data().write(to:URL(fileURLWithPath:second+"/memo.txt"))
        let request=NativeFiles.Request(operation:"file_search_all",requestID:UUID().uuidString.lowercased(),folder:nil,alias:"all",path:nil,query:"memo")
        let result=try NativeFiles.execute(request,roots:["documents":first,"desktop":second,"downloads":home+"/Downloads"],home:home)
        XCTAssertEqual(result.roots?["downloads"]?.reasons,["inaccessible_or_changed"])
        XCTAssertEqual(result.roots?["desktop"]?.paths,["memo.txt"])
        XCTAssertEqual(result.roots?["desktop"]?.truncated,false)
        XCTAssertEqual(result.roots?["documents"]?.paths.count,10)
        XCTAssertEqual(result.roots?["documents"]?.reasons,["results"])
        XCTAssertEqual(result.truncated,true)
    }
}
