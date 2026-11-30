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
    private let paper = NativePalette.canvas
    private let bulletinInk = NativePalette.ink
    private let rule = NativePalette.line
    private var issueDate: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.timeZone = TimeZone(identifier: "Asia/Seoul")
        formatter.dateFormat = "yyyy년 M월 d일 (E)"
        return formatter.string(from: Date())
    }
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
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 12) {
                    Image("JaegunBrandMark").renderingMode(.original).resizable().scaledToFit()
                        .frame(width: 32, height: 42).accessibilityHidden(true)
                    NavigationLink { NativeChurchSummaryView() } label: {
                        Text(mastheadName)
                            .font(.system(.title3, design: .serif, weight: .bold))
                            .foregroundStyle(bulletinInk)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                .padding(.bottom, 14)
                VStack(spacing: 3) {
                    Rectangle().frame(height: 2)
                    Rectangle().frame(height: 1)
                }.foregroundStyle(bulletinInk).accessibilityHidden(true)
                TimelineView(.periodic(from: .now, by: 60)) { _ in
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(issueDate)
                            Spacer(minLength: 8)
                            Text("공동체 주보").fontWeight(.semibold)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(issueDate)
                            Text("공동체 주보").fontWeight(.semibold)
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(NativePalette.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 14)
                }
                Divider().overlay(rule)
                if !NativeReleaseScope.coreV1 {
                    NativeFaithHomeSummary()
                    Divider().overlay(rule)
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("교회 공지")
                        .font(.system(.headline, design: .serif, weight: .bold))
                        .foregroundStyle(NativePalette.orange)
                    if loading { ProgressView("소식을 불러오고 있습니다") }
                    else if let error { NativeFailureView(message: error) { Task { await load() } } }
                    else if let pinned {
                        NavigationLink { NativePostDetailView(post: pinned) } label: {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(nativeText(pinned, "title", fallback: "제목 없음"))
                                    .font(.system(.title3, design: .serif, weight: .bold))
                                    .foregroundStyle(bulletinInk)
                                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                                Text(nativeText(pinned, "body"))
                                    .font(.subheadline).foregroundStyle(NativePalette.muted)
                                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                                Text(nativeText(pinned, "author_label", fallback: "공동체 회원"))
                                    .font(.caption.weight(.medium)).foregroundStyle(NativePalette.muted)
                                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                                Label("공지 보기", systemImage: "arrow.right")
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(NativePalette.orange)
                                    .padding(.top, 2)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(16)
                            .background(NativePalette.orange.opacity(0.07))
                            .overlay(alignment: .leading) {
                                Rectangle().fill(NativePalette.orange).frame(width: 3)
                            }
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    } else { Text("등록된 공지가 없습니다.").font(.subheadline).foregroundStyle(NativePalette.muted) }
                }.padding(.vertical, 20)
                Divider().overlay(rule)
                VStack(alignment: .leading, spacing: 0) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("게시글").font(.system(.headline, design: .serif, weight: .bold))
                            Spacer(minLength: 12)
                            feedLink
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            Text("게시글").font(.system(.headline, design: .serif, weight: .bold))
                            feedLink
                        }
                    }
                    .padding(.bottom, 4)
                    ForEach(Array(visiblePosts.prefix(3).enumerated()), id: \.offset) { index, post in
                        if index > 0 { Divider().overlay(rule) }
                        NavigationLink { NativePostDetailView(post: post) } label: {
                            HStack(alignment: .center, spacing: 12) {
                                bulletinPostSummary(post)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold)).foregroundStyle(NativePalette.muted)
                                    .accessibilityHidden(true)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    if !loading && visiblePosts.isEmpty && error == nil {
                        Text("아직 등록된 게시글이 없습니다.").font(.subheadline).foregroundStyle(NativePalette.muted).padding(.vertical, 8)
                    }
                }.padding(.vertical, 20)
                Divider().overlay(rule)
                VStack(alignment: .leading, spacing: 8) {
                    Text("소모임").font(.system(.headline, design: .serif, weight: .bold))
                    Text("교회 회원끼리 채널에서 대화를 이어가세요.").font(.subheadline).foregroundStyle(NativePalette.muted)
                    Divider().overlay(rule)
                    NavigationLink { NativeCommunityChatHubView() } label: {
                        HStack {
                            Label("소모임 찾기", systemImage: "person.2").font(.subheadline.weight(.semibold))
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(NativePalette.muted)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }.padding(.vertical, 20)
                Divider().overlay(rule)
                VStack(alignment: .leading, spacing: 8) {
                    Label("예배·일정", systemImage: "calendar")
                        .font(.system(.headline, design: .serif, weight: .bold)).foregroundStyle(NativePalette.blue)
                    NavigationLink { NativeEventOperationsView() } label: {
                        Label("모임 일정 확인", systemImage: "arrow.right")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(NativePalette.blue)
                            .frame(minHeight: 44)
                    }
                }.padding(.vertical, 20)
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
    private var feedLink: some View {
        NavigationLink { NativeFeedView() } label: {
            Label("전체 보기", systemImage: "arrow.right")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(bulletinInk)
                .frame(minHeight: 44)
        }
    }

    private func bulletinPostSummary(_ post: [String: Any]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(nativeText(post, "title", fallback: "제목 없음"))
                .font(.headline).foregroundStyle(bulletinInk)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
            Text(nativeText(post, "body"))
                .font(.subheadline).foregroundStyle(NativePalette.muted)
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
