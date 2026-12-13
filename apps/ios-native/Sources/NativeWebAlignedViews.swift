import SwiftUI

enum NativeCommunityNavigation {
    static let items = [("home", "홈", "house"), ("events", "모임", "calendar"), ("posts", "게시판", "doc.text"), ("chats", "채팅", "bubble.left"), ("more", "내 정보", "person.crop.circle")]
}

enum NativeMemberHomeScope: Equatable {
    case unavailable, noChurch, church(String)

    init(signedIn: Bool, consentRequired: Bool, context: [String: Any]) {
        guard signedIn, !consentRequired else { self = .unavailable; return }
        let membership = context["membership"] as? [String: Any] ?? [:]
        if nativeText(membership, "status") == "active" {
            self = .church(nativeText(membership, "organization_id"))
        } else {
            self = context["is_platform_admin"] as? Bool == true ? .noChurch : .unavailable
        }
    }
}

struct NativeMemberHomeView: View {
    @EnvironmentObject private var session: NativeSession
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var posts: [[String: Any]] = []
    @State private var loading = true
    @State private var error: String?
    @State private var requestID: UUID?
    @State private var loadedIdentity = ""
    @State private var churchName = ""
    @State private var churchNameIdentity = ""
    private let paper = NativeCommunityChrome.canvas
    private let bulletinInk = NativePalette.ink
    private let rule = NativeCommunityChrome.rule
    private var mastheadName: String {
        let membership = session.context["membership"] as? [String: Any] ?? [:]
        let sessionName = nativeText(membership, "organization_name")
        if !sessionName.isEmpty { return sessionName }
        return churchNameIdentity == identity && !churchName.isEmpty ? churchName : "재건 공동체"
    }
    private var scope: NativeMemberHomeScope {
        NativeMemberHomeScope(signedIn: session.signedIn, consentRequired: session.consentRequired, context: session.context)
    }
    private var identity: String {
        guard case .church(let churchID) = scope else { return "" }
        return "\(session.sessionGeneration):\(churchID)"
    }
    private var visiblePosts: [[String: Any]] { loadedIdentity == identity ? posts : [] }
    private var pinned: [String: Any]? { visiblePosts.first { $0["is_pinned"] as? Bool == true } }
    private var recentPosts: [[String: Any]] { visiblePosts.filter { !($0["is_pinned"] as? Bool ?? false) } }
    var body: some View {
        switch scope {
        case .unavailable:
            Color.clear
        case .noChurch:
            ContentUnavailableView(
                "소속 교회가 없습니다",
                systemImage: "building.2",
                description: Text("교회 공지와 게시글은 활성 교회 회원에게 표시됩니다.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(paper)
            .foregroundStyle(bulletinInk)
            .navigationBarTitleDisplayMode(.inline)
        case .church:
            bulletin
        }
    }

    private var bulletin: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .center, spacing: 12) {
                    Image("JaegunBrandMark").renderingMode(.original).resizable().scaledToFit()
                        .frame(width: 32, height: 42).accessibilityHidden(true)
                    NavigationLink { NativeChurchSummaryView() } label: {
                        Text(mastheadName)
                            .font(.system(.headline, design: .default, weight: .bold))
                            .foregroundStyle(bulletinInk)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Divider().overlay(rule)
                if !NativeReleaseScope.coreV1 {
                    NativeFaithHomeSummary()
                }
                VStack(alignment: .leading, spacing: 12) {
                    homeSectionHeader("공지사항", link: "전체보기") { NativeFeedView() }
                    if loading { ProgressView("소식을 불러오고 있습니다") }
                    else if let error { NativeFailureView(message: error) { Task { await load() } } }
                    else if let pinned {
                        NavigationLink { NativePostDetailView(post: pinned) } label: {
                            HStack(alignment: .center, spacing: 10) {
                                Text("공지")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(NativeCommunityChrome.accent)
                                    .padding(.horizontal, 10).padding(.vertical, 7)
                                    .background(NativeCommunityChrome.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                                Text(nativeText(pinned, "title", fallback: "제목 없음"))
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(bulletinInk)
                                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(NativePalette.muted)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(16)
                            .background(NativeCommunityChrome.card, in: RoundedRectangle(cornerRadius: 14))
                            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(rule.opacity(0.8)) }
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    } else { Text("등록된 공지가 없습니다.").font(.subheadline).foregroundStyle(NativePalette.muted) }
                }
                VStack(alignment: .leading, spacing: 10) {
                    homeSectionHeader("최근 커뮤니티 소식", link: "더보기") { NativeFeedView() }
                    ForEach(Array(recentPosts.prefix(2).enumerated()), id: \.offset) { _, post in
                        NavigationLink { NativePostDetailView(post: post) } label: {
                            bulletinPostSummary(post)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, 16)
                            .background(NativeCommunityChrome.card, in: RoundedRectangle(cornerRadius: 14))
                            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(rule.opacity(0.8)) }
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    if !loading && recentPosts.isEmpty && error == nil {
                        Text("아직 등록된 게시글이 없습니다.").font(.subheadline).foregroundStyle(NativePalette.muted).padding(.vertical, 8)
                    }
                }
                NativeHomeUpcomingGathering(identity: identity)
                VStack(alignment: .leading, spacing: 10) {
                    homeSectionHeader("소그룹·구역 소통", link: "내 모임") { NativeCommunityChatHubView() }
                    NavigationLink { NativeCommunityChatHubView() } label: {
                        HStack {
                            Label("채널과 소모임 보기", systemImage: "person.2").font(.subheadline.weight(.semibold))
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(NativePalette.muted)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(16)
                        .background(NativeCommunityChrome.card, in: RoundedRectangle(cornerRadius: 14))
                        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(rule.opacity(0.8)) }
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 20).padding(.top, 20).frame(maxWidth: 780).frame(maxWidth: .infinity)
        }.background(paper).foregroundStyle(bulletinInk)
            .safeAreaPadding(.bottom, 16)
            .scrollDismissesKeyboard(.interactively)
            .navigationBarTitleDisplayMode(.inline)
            .task(id: identity) {
                if loadedIdentity != identity { posts = []; loadedIdentity = ""; requestID = nil }
                await load()
            }
            .task(id: identity) { await loadChurchName() }
            .refreshable { await load() }
    }
    private func homeSectionHeader<Destination: View>(_ title: String, link: String, @ViewBuilder destination: () -> Destination) -> some View {
        HStack(alignment: .center) {
            Text(title).font(.headline.weight(.bold))
            Spacer(minLength: 8)
            NavigationLink(destination: destination) {
                Text(link).font(.subheadline.weight(.semibold))
                    .foregroundStyle(NativeCommunityChrome.accent).frame(minHeight: 44)
            }.buttonStyle(.plain)
        }
    }

    private func bulletinPostSummary(_ post: [String: Any]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("커뮤니티")
                .font(.caption.weight(.bold)).foregroundStyle(NativeCommunityChrome.accent)
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(NativeCommunityChrome.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            Text(nativeText(post, "title", fallback: "제목 없음"))
                .font(.headline).foregroundStyle(bulletinInk)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    postAuthor(post)
                    if post["is_pinned"] as? Bool == true {
                        Label("공지", systemImage: "pin.fill").foregroundStyle(NativePalette.orange)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    postAuthor(post)
                    if post["is_pinned"] as? Bool == true {
                        Label("공지", systemImage: "pin.fill").foregroundStyle(NativePalette.orange)
                    }
                }
            }
            .font(.caption.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 16)
    }

    private func postAuthor(_ post: [String: Any]) -> some View {
        Text(nativeText(post, "author_label", fallback: "공동체 회원"))
            .foregroundStyle(NativePalette.muted)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
    }
    private func loadChurchName() async {
        let actor = identity
        churchName = ""; churchNameIdentity = ""
        guard !actor.isEmpty else { return }
        let churchID = nativeText(session.context["membership"] as? [String: Any] ?? [:], "organization_id")
        guard UUID(uuidString: churchID) != nil else { return }
        do {
            let churches = try await session.api.rows("public_organization_directory", query: "select=id,display_name&id=eq.\(churchID)")
            guard identity == actor, !Task.isCancelled else { return }
            churchName = churches.first.map { nativeText($0, "display_name") } ?? ""
            churchNameIdentity = actor
        } catch {
            // The bulletin remains available if the public directory cannot be read.
        }
    }
    private func load() async {
        let actor = identity
        guard !actor.isEmpty, requestID == nil else { return }
        let request = UUID(); requestID = request
        loading = posts.isEmpty; error = nil
        defer { if requestID == request { requestID = nil; loading = false } }
        let churchID = nativeText(session.context["membership"] as? [String: Any] ?? [:], "organization_id")
        guard UUID(uuidString: churchID) != nil else { posts = []; return }
        do {
            guard let rows = try await session.api.rpc("list_community_posts", body: ["p_limit": 20]) as? [[String: Any]] else { throw NativeAPIError.invalidData }
            guard identity == actor, requestID == request, !Task.isCancelled else { return }
            posts = rows; loadedIdentity = actor
        } catch {
            guard identity == actor, requestID == request, !Task.isCancelled else { return }
            if !NativeBoardPolicy.mayRetainProtectedRows(after: error) { posts = []; loadedIdentity = "" }
            self.error = "교회 소식을 불러오지 못했습니다. 연결과 접근 권한을 확인해 주세요."
        }
    }
}

/// An independent, actor-bound preview keeps the post feed usable when the calendar is slow.
private struct NativeHomeUpcomingGathering: View {
    @EnvironmentObject private var session: NativeSession
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let identity: String
    @State private var occurrence: NativeCalendarOccurrence?
    @State private var loadedIdentity = ""
    @State private var requestID: UUID?
    @State private var loading = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("다가오는 모임").font(.headline.weight(.bold))
                Spacer(minLength: 8)
                NavigationLink { NativeEventOperationsView() } label: {
                    Text("전체 일정").font(.subheadline.weight(.semibold))
                        .foregroundStyle(NativeCommunityChrome.accent).frame(minHeight: 44)
                }.buttonStyle(.plain)
            }
            if loading {
                ProgressView("일정을 불러오고 있습니다").frame(minHeight: 44)
            } else if failed {
                VStack(alignment: .leading, spacing: 6) {
                    Text("일정을 불러오지 못했습니다.").font(.subheadline).foregroundStyle(NativePalette.muted)
                    Button("다시 불러오기") { Task { await load() } }.frame(minHeight: 44)
                }
            } else if loadedIdentity == identity, let occurrence {
                NavigationLink { NativeGatheringRSVPView(occurrence: occurrence.row) } label: {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text(NativeCalendarDates.label(occurrence.startsAt, format: "M월 d일 (E) HH:mm"))
                                .font(.caption.weight(.bold)).foregroundStyle(NativeCommunityChrome.accent)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(NativeCommunityChrome.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right").foregroundStyle(NativePalette.muted)
                        }
                        Text(nativeText(occurrence.row, "title", fallback: "모임"))
                            .font(.headline).foregroundStyle(NativePalette.ink)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                        if !nativeText(occurrence.row, "location_text").isEmpty {
                            Text(nativeText(occurrence.row, "location_text"))
                                .font(.subheadline).foregroundStyle(NativePalette.muted)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                        }
                        Text("참석 응답")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(NativeCommunityChrome.accent)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(NativeCommunityChrome.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                    .background(NativeCommunityChrome.card, in: RoundedRectangle(cornerRadius: 14))
                    .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(NativeCommunityChrome.rule.opacity(0.8)) }
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
            } else {
                Text("가까운 30일 안에 예정된 모임이 없습니다.")
                    .font(.subheadline).foregroundStyle(NativePalette.muted)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
        }
        .task(id: identity) {
            requestID = nil; occurrence = nil; loadedIdentity = ""; failed = false
            await load()
        }
    }

    @MainActor private func load() async {
        let actor = identity
        guard !actor.isEmpty, requestID == nil else { return }
        let request = UUID(); requestID = request; loading = true; failed = false
        defer { if requestID == request { requestID = nil; loading = false } }
        do {
            async let scopeResult = session.api.rpc("get_my_event_scopes")
            async let clockResult = session.api.rpc("get_sensitive_action_auth_status")
            guard let scopeRows = try await scopeResult as? [[String: Any]],
                  let clock = try await clockResult as? [String: Any],
                  let now = NativeEventDraft.parseDate(nativeText(clock, "server_now")),
                  let end = NativeCalendarDates.calendar.date(byAdding: .day, value: 30, to: now)
            else { throw NativeAPIError.invalidData }
            let scopes = try Set(scopeRows.map { try NativeEventScope(row: $0).id })
            let events = try await NativeCalendarLoader.fetch(range: DateInterval(start: now, end: end), isCurrent: {
                identity == actor && requestID == request
            }) { range, limit in
                guard let rows = try await session.api.rpc("list_event_occurrences", body: [
                    "p_from": NativeCalendarDates.queryDate(range.start), "p_to": NativeCalendarDates.queryDate(range.end),
                    "p_scope_id": NSNull(), "p_limit": limit
                ]) as? [[String: Any]] else { throw NativeAPIError.invalidData }
                return rows
            }
            guard identity == actor, requestID == request, !Task.isCancelled else { return }
            guard events.allSatisfy({ scopes.contains($0.scopeID) }) else { throw NativeAPIError.invalidData }
            occurrence = events.filter {
                nativeText($0.row, "event_status") == "scheduled" && nativeText($0.row, "occurrence_status") != "cancelled"
            }.min { $0.startsAt < $1.startsAt }
            loadedIdentity = actor
        } catch {
            guard identity == actor, requestID == request, !Task.isCancelled else { return }
            occurrence = nil; loadedIdentity = ""; failed = true
        }
    }
}

struct NativePostDetailView: View {
    let post: [String: Any]
    var body: some View {
        NativeBoardPostDetailView(postID: nativeText(post, "id"))
    }
}

struct NativeChurchSummaryView: View {
    @EnvironmentObject private var session: NativeSession
    @State private var churches: [[String: Any]] = []
    @State private var error: String?
    @State private var loading = true
    private var churchID: String { nativeText(session.context["membership"] as? [String: Any] ?? [:], "organization_id") }
    var body: some View {
        List {
            Section("내 교회") {
                if loading { ProgressView("교회 정보를 불러오고 있습니다") }
                if let error { Text(error).foregroundStyle(.red) }
                if !loading && churches.isEmpty && error == nil { Text("확인할 소속 교회가 없습니다.").foregroundStyle(NativePalette.muted) }
                ForEach(churches.indices, id: \.self) { index in
                    let church = churches[index]
                    Label(nativeText(church, "display_name"), systemImage: "building.2").font(.headline)
                    Text(nativeText(church, "presbytery")).foregroundStyle(NativePalette.muted)
                }
            }
            Section("공동체") {
                NavigationLink("교회 채널·개인 대화") { NativeCommunityChatHubView() }
                NavigationLink("예배·모임 일정") { NativeEventOperationsView() }
                if !NativeReleaseScope.coreV1 {
                    NavigationLink("조직·명단·직책 이력") { NativeGovernanceView() }
                }
            }
        }.navigationTitle("교회").nativePageStyle().task { await load() }.refreshable { await load() }
    }
    private func load() async {
        loading = true; error = nil
        guard UUID(uuidString: churchID) != nil else { churches = []; loading = false; return }
        do { churches = try await session.api.rows("public_organization_directory", query: "select=id,display_name,presbytery&id=eq.\(churchID)") }
        catch { churches = []; self.error = "교회 정보를 불러오지 못했습니다." }
        loading = false
    }
}

struct NativeAILandingView: View {
    var body: some View { NativeAIDraftView() }
}
