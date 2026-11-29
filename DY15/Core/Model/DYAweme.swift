import Foundation

struct DYAuthor: Decodable {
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
        nickname = c.dyString(.nickname)
        // avatar_thumb 与播放地址同构：{"url_list": [...], "uri": ...}
        avatar = (try? c.decode(DYPlayAddr.self, forKey: .avatarThumb))?.urlList.first
    }
}

struct DYPlayAddr: Decodable {
    let urlList: [String]

    enum CodingKeys: String, CodingKey {
        case urlList = "url_list"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        urlList = (try? c.decode([String].self, forKey: .urlList)) ?? []
    }
}

struct DYVideo: Decodable {
    let playAddr: DYPlayAddr?
    let cover: DYPlayAddr?
    let duration: Int?

    enum CodingKeys: String, CodingKey {
        case playAddr = "play_addr"
        case cover
        case duration
    }

    /// 抖音返回的播放地址里 `playwm` 是带水印的，`play` 是无水印直链。
    var bestURL: URL? {
        guard let raw = playAddr?.urlList.first else { return nil }
        let fixed = raw.replacingOccurrences(of: "/playwm/", with: "/play/")
        return URL(string: fixed)
    }

    var coverURL: URL? {
        guard let raw = cover?.urlList.first else { return nil }
        return URL(string: raw)
    }
}

struct DYStatistics: Decodable {
    let diggCount: Int?
    let commentCount: Int?
    let shareCount: Int?
    let playCount: Int?

    enum CodingKeys: String, CodingKey {
        case diggCount = "digg_count"
        case commentCount = "comment_count"
        case shareCount = "share_count"
        case playCount = "play_count"
    }
}

struct DYAweme: Decodable, Identifiable {
    let awemeId: String
    let desc: String?
    let author: DYAuthor?
    let video: DYVideo?
    let statistics: DYStatistics?

    var id: String { awemeId }

    enum CodingKeys: String, CodingKey {
        case awemeId = "aweme_id"
        case desc, author, video, statistics
    }
}

/// tab/feed 的响应：`has_more` 决定还要不要继续拉，`max_cursor` 是下一页游标。
struct DYFeedPage: Decodable {
    let awemeList: [DYAweme]
    let hasMore: Bool
    let maxCursor: Int64?

    enum CodingKeys: String, CodingKey {
        case awemeList = "aweme_list"
        case hasMore = "has_more"
        case maxCursor = "max_cursor"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        awemeList = (try? c.decode([DYAweme].self, forKey: .awemeList)) ?? []
        // has_more 有时是 true/false，有时是 1/0
        if let flag = try? c.decode(Bool.self, forKey: .hasMore) {
            hasMore = flag
        } else if let flag = try? c.decode(Int.self, forKey: .hasMore) {
            hasMore = flag != 0
        } else {
            hasMore = false
        }
        maxCursor = try? c.decode(Int64.self, forKey: .maxCursor)
    }
}

extension KeyedDecodingContainer {
    /// 抖音同一字段有时给 String、有时给 Int，统一按字符串取。
    func dyString(_ key: Key) -> String? {
        if let v = try? decode(String.self, forKey: key) { return v }
        if let v = try? decode(Int64.self, forKey: key) { return String(v) }
        return nil
    }
}
