import Foundation
import CoreGraphics

struct DYAuthor: Decodable {
    let uid: String?
    let secUid: String?
    let nickname: String?
    let avatar: String?

    enum CodingKeys: String, CodingKey {
        case uid, nickname
        case secUid = "sec_uid"
        case avatarThumb = "avatar_thumb"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uid = c.dyString(.uid)
        secUid = c.dyString(.secUid)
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

struct DYBitRate: Decodable {
    let gearName: String?
    let bitRate: Int?
    let playAddr: DYPlayAddr?

    enum CodingKeys: String, CodingKey {
        case gearName = "gear_name"
        case bitRate = "bit_rate"
        case playAddr = "play_addr"
    }
}

struct DYVideo: Decodable {
    let playAddr: DYPlayAddr?
    /// 单独给出的 H.264 版本，兼容性比默认（可能 HEVC）好。
    let playAddrH264: DYPlayAddr?
    let bitRates: [DYBitRate]
    let cover: DYPlayAddr?
    let duration: Int?
    let width: Int?
    let height: Int?

    enum CodingKeys: String, CodingKey {
        case playAddr = "play_addr"
        case playAddrH264 = "play_addr_h264"
        case bitRates = "bit_rate"
        case cover
        case duration
        case width
        case height
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        playAddr = try? c.decode(DYPlayAddr.self, forKey: .playAddr)
        playAddrH264 = try? c.decode(DYPlayAddr.self, forKey: .playAddrH264)
        bitRates = (try? c.decode([DYBitRate].self, forKey: .bitRates)) ?? []
        cover = try? c.decode(DYPlayAddr.self, forKey: .cover)
        duration = try? c.decode(Int.self, forKey: .duration)
        width = try? c.decode(Int.self, forKey: .width)
        height = try? c.decode(Int.self, forKey: .height)
    }

    /// 按"实测可播率"排序的候选地址列表。
    ///
    /// 关键事实（沙箱内实测）：`play_addr.url_list` 第一条往往指向
    /// `v26-web-prime.douyinvod.com` 的直链，服务端直接 403；
    /// 而同一批里 `https://www.douyin.com/aweme/v1/play/?video_id=...`
    /// 这条官方跳转链接会 302 到 `v26-web.douyinvod.com` 并返回 200 video/mp4。
    /// 所以必须优先挑跳转链接，不能盲取第一条。
    var playbackURLs: [URL] {
        var ordered: [URL] = []

        func push(_ raw: String?) {
            guard let raw else { return }
            let fixed = raw.replacingOccurrences(of: "/playwm/", with: "/play/")
            guard let url = URL(string: fixed) else { return }
            if !ordered.contains(url) { ordered.append(url) }
        }

        let main = playAddr?.urlList ?? []
        let h264 = playAddrH264?.urlList ?? []
        let fromBitRates = bitRates
            .sorted { ($0.bitRate ?? .max) < ($1.bitRate ?? .max) }
            .flatMap { $0.playAddr?.urlList ?? [] }

        // 1) 官方跳转接口：最可靠
        for raw in main + h264 + fromBitRates where raw.contains("/aweme/v1/play") {
            push(raw)
        }
        // 2) H.264 直链
        for raw in h264 { push(raw) }
        // 3) 默认直链
        for raw in main { push(raw) }
        // 4) 各档码率的直链
        for raw in fromBitRates { push(raw) }

        return ordered
    }

    var coverURL: URL? {
        guard let raw = cover?.urlList.first else { return nil }
        return URL(string: raw)
    }

    /// 可选清晰度。同一档位在 `bit_rate` 里可能出现多次，按显示名去重、留码率高的那个。
    var qualityOptions: [DYQuality] {
        var best: [String: DYQuality] = [:]
        for rate in bitRates {
            guard let gear = rate.gearName, !gear.isEmpty else { continue }
            let urls = rate.playAddr?.urlList ?? []
            guard let raw = urls.first(where: { $0.contains("/aweme/v1/play") }) ?? urls.first,
                  let url = URL(string: raw) else { continue }
            let label = DYQuality.displayName(for: gear)
            let bitRate = rate.bitRate ?? 0
            if let existing = best[label], existing.bitRate >= bitRate { continue }
            best[label] = DYQuality(label: label, url: url, bitRate: bitRate)
        }
        // 码率从高到低排，最上面是"最高画质"
        return best.values.sorted { $0.bitRate > $1.bitRate }
    }

    /// 画面宽高比，用于首帧前先摆好位置，避免"先铺满再跳"。
    var aspectRatio: CGFloat? {
        guard let w = width, let h = height, w > 0, h > 0 else { return nil }
        return CGFloat(w) / CGFloat(h)
    }
}

struct DYQuality: Identifiable, Equatable {
    let label: String
    let url: URL
    let bitRate: Int

    var id: String { label }

    static func displayName(for gear: String) -> String {
        if gear.contains("1440") { return "2K" }
        if gear.contains("1080") { return "1080P" }
        if gear.contains("720") { return "720P" }
        if gear.contains("540") { return "540P" }
        if gear.contains("480") { return "480P" }
        if gear.contains("360") { return "360P" }
        return gear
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
