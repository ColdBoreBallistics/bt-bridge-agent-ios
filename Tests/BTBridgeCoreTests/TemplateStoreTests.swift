import Testing
import Foundation
@testable import BTBridgeCore

struct TemplateStoreTests {
    private func tempRoot() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("btstore-\(UUID().uuidString)")
        return dir
    }

    @Test func saveThenGet() {
        let store = TemplateStore(root: tempRoot())
        let ok = store.save(id: "builtin.wf-display", version: "1.0.0",
                            content: #"{"type":"display","id":"builtin.wf-display"}"#)
        #expect(ok)
        let got = store.get(id: "builtin.wf-display", version: "1.0.0")
        #expect(got?["type"] as? String == "display")
    }

    @Test func rejectsPathTraversalId() {
        let store = TemplateStore(root: tempRoot())
        #expect(store.save(id: "../../evil", version: "1.0.0", content: "{}") == false)
        #expect(store.get(id: "../../evil", version: "1.0.0") == nil)
    }

    @Test func rejectsBadVersion() {
        let store = TemplateStore(root: tempRoot())
        #expect(store.save(id: "builtin.x", version: "../evil", content: "{}") == false)
    }

    @Test func rejectsEmptyIdOrVersion() {
        let store = TemplateStore(root: tempRoot())
        #expect(store.save(id: "", version: "1.0.0", content: "{}") == false)
        #expect(store.save(id: "builtin.x", version: "", content: "{}") == false)
    }

    @Test func multipleVersionsCoexist() {
        let store = TemplateStore(root: tempRoot())
        #expect(store.save(id: "builtin.x", version: "1.0.0", content: #"{"v":1}"#))
        #expect(store.save(id: "builtin.x", version: "2.0.0", content: #"{"v":2}"#))
        #expect(store.get(id: "builtin.x", version: "1.0.0")?["v"] as? Int == 1)
        #expect(store.get(id: "builtin.x", version: "2.0.0")?["v"] as? Int == 2)
    }

    @Test func localVersionsListsSaved() {
        let store = TemplateStore(root: tempRoot())
        _ = store.save(id: "builtin.a", version: "1.0.0", content: "{}")
        _ = store.save(id: "builtin.b", version: "2.0.0", content: "{}")
        let refs = store.localVersions()
        #expect(refs.contains(TemplateRef(id: "builtin.a", version: "1.0.0")))
        #expect(refs.contains(TemplateRef(id: "builtin.b", version: "2.0.0")))
    }

    @Test func loadFromDiskRehydratesCache() {
        let root = tempRoot()
        do {
            let store = TemplateStore(root: root)
            _ = store.save(id: "builtin.persist", version: "1.0.0", content: #"{"k":"v"}"#)
        }
        // New store over the same root must find the saved template after load.
        let store2 = TemplateStore(root: root)
        store2.loadFromDisk()
        #expect(store2.get(id: "builtin.persist", version: "1.0.0")?["k"] as? String == "v")
    }
}
