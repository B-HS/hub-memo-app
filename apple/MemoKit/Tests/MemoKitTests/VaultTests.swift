import Foundation
import MemoCore
import Testing

@testable import MemoKit

struct VaultCryptoTests {
    private let derivation = Derivation(iterations: 600_000, salt: "AAECAwQFBgcICQoLDA0ODw==")

    /// Everything here was made by the code of the web.
    @Test func whatTheWebHasLockedOpens() async throws {
        let password = "비밀번호 열두글자"
        let passwordKey = try await VaultCrypto.passwordKey(password, derivation)
        let wrapped = "dHWzpSnDsS6G/VA8YAlsgUvmCAT7KQn1bbhxuQq3IFT3PR+5JQVtEa8OSf0NCQD+ysanjdljUI43dRkW"
        let recovery = "dvvlJI0LyOfdkJBvSl5P3a5iMglU77ysLnfv5aa1fXDqI7qpinTblb7+XIgui1kccvJGGOBL4zDIkQj8"
        let vaultKey = try VaultCrypto.unwrap(wrapped, with: passwordKey, for: "vault-1")
        let code = try #require(VaultCrypto.readRecoveryCode("o123 4567 89ab cdef ghjk mnpq rstv wxyz"))
        #expect(try VaultCrypto.unwrap(recovery, with: VaultCrypto.recoveryKey(code), for: "vault-1") == vaultKey)
        #expect(throws: (any Error).self) { try VaultCrypto.unwrap(wrapped, with: passwordKey, for: "vault-2") }

        let page = "ihYJ+3wPjv3N9ydC73mkMi/qRANG6T5rCCEgBgrVH8fwxXk3/O39NkB1MKHJnKhZMsTtBme3QYG00lev"
        let content =
            "sXah0rXm0fP9z+3/HBGUO5Lb0MRx+R2RcS5FwtieisJwBQPKXriygK2g8LZSWqbcRMICKTtQFbi+uXwai8H5GF4n7nevg5M/Sri5xDPyjxl21/ZrYnH4q04u+dIXpaH588x4Xo01bKFAk5sF68d1V+cr0mreMQq87XB7wuUscEz+ogWl52qk0R883o1gTlccSgCDAFIn6RExZOS5X4MK8j1dB/4INFzLe+1UpDb5CxlUWFqz"
        let key = try VaultCrypto.unwrap(page, with: vaultKey, for: "page-1")
        let text = try SealedText(try #require(Data(base64Encoded: content)), with: key, of: "page-1")
        #expect(text.schemaVersion == 3)
        #expect(text.files["f1"] == FileInfo(kind: .image, name: "가.png", mimeType: "image/png", sizeBytes: 3, width: 1, height: 2))
        #expect(text.update == Data([1, 2, 3, 4]))
    }

    @Test func recoveryCodesAreReadAsPeopleWriteThem() throws {
        let code = VaultCrypto.makeRecoveryCode()
        #expect(code.count == 39)
        #expect(VaultCrypto.readRecoveryCode(code.lowercased().replacing("-", with: " ")) == code)
        #expect(VaultCrypto.readRecoveryCode("짧은 글") == nil)
        #expect(VaultCrypto.makeRecoveryCode() != code)
    }
}

@MainActor struct LockedMemoTests {
    private let hub = MemoryHub()

    private func makeStore() async -> MemoStore {
        let store = MemoStore(userId: "me", api: hub, folder: makeFolder(), delays: .fast)
        await store.start()
        return store
    }

    private func write(_ text: String, into body: MemoBody) {
        guard let last = body.core.lines().last else { return }
        body.edit { $0.insertText(point: BodyPoint(key: last.key, at: 0), text: text, marks: []) }
    }

    private func lockOne() async throws -> MemoStore {
        await hub.put(makePage("a", "비밀"))
        try await hub.write("처음 ", into: "a")
        let store = await makeStore()
        try await store.vault.load()
        try await store.vault.commit(try await store.vault.prepare(password: "password-1", hint: ""))
        try await store.lock("a")
        try await wait { store.pages["a"]?.isLocked == true }
        return store
    }

    @Test func onlyThePasswordOpensALockedMemo() async throws {
        let store = try await lockOne()
        let body = store.openBody("a")
        try await wait { body.status == .ready }
        #expect(body.core.snippet() == "처음")
        #expect(await hub.text(of: "a") == "")
        write("둘째 ", into: body)
        try await wait { await hub.sealed["a"]?.revision == 3 }
        #expect(try await store.database.readBody("a").body?.sealed != nil)
        #expect(store.pages["a"]?.snippet == "")

        await store.closeVault()
        #expect(body.status == .locked)
        #expect(body.core.snippet() == "")
        #expect(try await store.readLocked("a") == nil)

        let other = await makeStore()
        try await wait { other.vault.keys != nil }
        let opened = other.openBody("a")
        try await wait { opened.status == .locked }
        #expect(await other.vault.open(password: "other-pass") == false)
        #expect(await other.vault.open(password: "password-1"))
        try await wait { opened.status == .ready }
        #expect(opened.core.snippet() == "둘째 처음")
        store.stop()
        other.stop()
    }

    @Test func textsOfTwoDevicesComeTogether() async throws {
        let store = try await lockOne()
        let other = await makeStore()
        try await wait { other.vault.keys != nil }
        #expect(await other.vault.open(password: "password-1"))
        let (one, two) = (store.openBody("a"), other.openBody("a"))
        try await wait { one.status == .ready && two.status == .ready }
        write("하나 ", into: one)
        write("둘 ", into: two)
        try await wait { [one, two].allSatisfy { $0.core.snippet().contains("하나") && $0.core.snippet().contains("둘") } }
        #expect(one.core.snippet() == two.core.snippet())
        store.stop()
        other.stop()
    }

    @Test func aFileIsEncryptedAndComesBack() async throws {
        let content = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data("picture".utf8).write(to: content)
        let info = FileInfo(kind: .file, name: "계약서.pdf", mimeType: "application/pdf", sizeBytes: 7)
        await hub.put("f", info, content: content)
        let body = try Body.open(updates: [])
        _ = try body.insertBlock(key: body.lines()[0].key, block: info.block("f").text)
        await hub.put(makePage("a", "비밀"), body)
        let store = await makeStore()
        try await store.vault.load()
        try await store.vault.commit(try await store.vault.prepare(password: "password-1", hint: ""))
        try await store.lock("a")

        let text = try #require(try await store.readLocked("a"))
        let (id, known) = try #require(text.files.first)
        #expect(id != "f" && known == info)
        #expect(try await hub.readFile(id).info.name == "locked")
        #expect(try await hub.content(of: id) != Data("picture".utf8))
        let file = store.files.open(id)
        try await wait { file.status == .ready }
        #expect(file.info == info)
        let url = try #require(file.url)
        #expect(try Data(contentsOf: url) == Data("picture".utf8))

        let opened = try #require(try await store.openForExport("a") { $0.title })
        #expect(opened.markdown.contains("](/app/f/\(id))") && opened.files[id]?.name == "계약서.pdf")

        await store.closeVault()
        #expect(try await store.openForExport("a", name: \.title) == nil)
        #expect(file.url == nil && !FileManager.default.fileExists(atPath: url.path))
        #expect(await store.vault.open(password: "password-1"))
        try await store.unlock("a")
        try await wait { store.pages["a"]?.isLocked == false }
        #expect(await hub.bodies["a"] != nil)
        store.stop()
    }

    @Test func theRecoveryKeyLeadsToANewPassword() async throws {
        await hub.put(makePage("a"))
        let store = await makeStore()
        try await store.vault.load()
        let prepared = try await store.vault.prepare(password: "password-1", hint: "힌트")
        try await store.vault.commit(prepared)
        #expect(try await store.vault.changePassword("wrong", isRecoveryCode: false, to: "password-2", hint: "") == false)
        #expect(try await store.vault.changePassword(prepared.recoveryCode, isRecoveryCode: true, to: "password-2", hint: ""))
        await store.closeVault()
        #expect(await store.vault.open(password: "password-1") == false)
        #expect(await store.vault.open(password: "password-2"))
        #expect(store.vault.canLock)
        store.stop()
    }
}
