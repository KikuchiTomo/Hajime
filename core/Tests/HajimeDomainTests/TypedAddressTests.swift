import Testing
@testable import HajimeDomain

@Suite("打ったとおりに入れるメールアドレスと URL(R-28)")
struct TypedAddressTests {
    @Test("メールアドレスと URL の形を見分ける", arguments: [
        "tanaka@example.co", "tanaka@example.com", "yamada.taro@example.co.jp", "foo_bar@example.com", "taro+news@example.com",
        "yamada-taro@example.com", "https://example.com/path?q=1", "http://a", "www.example.com", "www.example.com/a", "A@B.JP",
    ])
    func address(typed: String) {
        #expect(TypedAddress.isAddress(typed))
    }

    @Test("形のそろっていないものと，日本語の文に現れる並びは見分けない", arguments: [
        "tanaka@toukyou", "tanaka@example.", "tanaka@example.c", "@tanaka", "tanaka@", "a@b@c.com", "tanaka@exa mple.com", "http://", "https:/",
        "www.", "www.example", "kyou.asita", "3.14", "example.com", "tanaka@.com", "tanaka@example..com", "",
    ])
    func notAddress(typed: String) {
        #expect(!TypedAddress.isAddress(typed))
    }

    @Test("長すぎる並びは見分けない")
    func tooLong() {
        #expect(!TypedAddress.isAddress(String(repeating: "a", count: DefaultSettings.maximumTypedAddressLength) + "@example.com"))
    }
}
