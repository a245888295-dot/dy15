import Foundation
import CryptoKit

/// 抖音网页端 `x-secsdk-web-signature` 的本地实现。
///
/// 网页 SDK（`@byted/secsdk-strategy` v1.0.40，project-id=34）算的就是：
///
///     sig = md5("\(uifid)_\(秒级时间戳)_\(salt)_\(urlSearchParams 序列化后的 query)")
///
/// 没有 nonce、没有会话状态，同一秒内两次调用结果完全相同。
/// 线上实测：只带这一组参数、不带 a_bogus，`/aweme/v1/web/tab/feed/` 返回完整数据。
enum DYWebSign {

    /// 抖音 web 项目（project-id=34）的字符串表第 39 项。换项目要换这个值。
    static let salt = "A96D855A08C0A9707F8BEF0D9A527E4E"

    /// 与 JS `URLSearchParams.toString()` 对齐：`A-Z a-z 0-9 * - . _` 不转义，
    /// 其余按 UTF-8 逐字节 `%XX`（大写）。不能用 `+` 表示空格——服务端会当成字面量。
    static func encode(_ value: String) -> String {
        var out = ""
        out.reserveCapacity(value.count * 3)
        let unreserved = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789*-._")
        for byte in value.utf8 {
            let scalar = Character(UnicodeScalar(byte))
            if byte < 0x80, unreserved.contains(scalar) {
                out.append(scalar)
            } else {
                out += String(format: "%%%02X", byte)
            }
        }
        return out
    }

    /// 按给定顺序拼 query。顺序本身就是签名输入的一部分，不能排序。
    static func query(_ pairs: [(String, String)]) -> String {
        pairs.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&")
    }

    static func md5Hex(_ input: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// 返回最终 query（含 `uifid`、`timestamp`、`x-secsdk-web-signature`）与要带的请求头。
    static func sign(pairs: [(String, String)],
                     uifid: String,
                     timestamp: Int = Int(Date().timeIntervalSince1970)) -> (query: String, headers: [String: String]) {
        var covered = pairs
        if !covered.contains(where: { $0.0 == "uifid" }) {
            covered.append(("uifid", uifid))
        }
        let stamp = String(timestamp)
        covered.append(("timestamp", stamp))

        let base = query(covered)
        let signature = md5Hex("\(uifid)_\(stamp)_\(salt)_\(base)")

        return (
            base + "&x-secsdk-web-signature=\(signature)",
            [
                "uifid": uifid,
                "x-secsdk-web-signature": signature,
                "x-secsdk-web-expire": stamp
            ]
        )
    }
}
