import Foundation

struct DYCommentUser: Decodable {
    let uid: String?
    let nickname: String?
    let avatar: String?

    enum CodingKeys: String, CodingKey {
        case uid, nickname
        case avatarThumb = "avatar_thumb"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uid = c.dyString(.uid)
        nickname = try? c.decode(String.self, forKey: .nickname)
        avatar = (try? c.decode(DYPlayAddr.self, forKey: .avatarThumb))?.urlList.first
    }
}

struct DYComment: Decodable, Identifiable {
    let cid: String
    let text: String
    let user: DYCommentUser?
    let diggCount: Int
    let createTime: Int
    let replyTotal: Int
    let ipLabel: String?

    var id: String { cid }

    enum CodingKeys: String, CodingKey {
        case cid, text, user
        case diggCount = "digg_count"
        case createTime = "create_time"
        case replyTotal = "reply_comment_total"
        case ipLabel = "ip_label"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cid = c.dyString(.cid) ?? UUID().uuidString
        text = (try? c.decode(String.self, forKey: .text)) ?? ""
        user = try? c.decode(DYCommentUser.self, forKey: .user)
        diggCount = (try? c.decode(Int.self, forKey: .diggCount)) ?? 0
        createTime = (try? c.decode(Int.self, forKey: .createTime)) ?? 0
        replyTotal = (try? c.decode(Int.self, forKey: .replyTotal)) ?? 0
        ipLabel = try? c.decode(String.self, forKey: .ipLabel)
    }

    /// "3 天前"这种相对时间，抖音网页也是这么显示的。
    var relativeTime: String {
        guard createTime > 0 else { return "" }
        let seconds = Int(Date().timeIntervalSince1970) - createTime
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(seconds / 60) 分钟前" }
        if seconds < 86400 { return "\(seconds / 3600) 小时前" }
        if seconds < 86400 * 30 { return "\(seconds / 86400) 天前" }
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd"
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(createTime)))
    }
}

struct DYCommentPage: Decodable {
    let comments: [DYComment]
    let cursor: Int
    let hasMore: Bool
    let total: Int

    enum CodingKeys: String, CodingKey {
        case comments, cursor, total
        case hasMore = "has_more"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        comments = (try? c.decode([DYComment].self, forKey: .comments)) ?? []
        cursor = (try? c.decode(Int.self, forKey: .cursor)) ?? 0
        total = (try? c.decode(Int.self, forKey: .total)) ?? 0
        if let flag = try? c.decode(Bool.self, forKey: .hasMore) {
            hasMore = flag
        } else if let flag = try? c.decode(Int.self, forKey: .hasMore) {
            hasMore = flag != 0
        } else {
            hasMore = false
        }
    }
}
