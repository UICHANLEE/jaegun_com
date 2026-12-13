import SwiftUI

// Product release scope only; never a replacement for server authorization.
enum NativeReleaseScope { static let coreV1 = true }

func nativeText(_ row: [String: Any], _ key: String, fallback: String = "") -> String {
    row[key] as? String ?? fallback
}

private struct NativeTabActiveKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    var nativeTabActive: Bool {
        get { self[NativeTabActiveKey.self] }
        set { self[NativeTabActiveKey.self] = newValue }
    }
}

struct NativeCommunityTabs: View {
    @EnvironmentObject private var session: NativeSession
    private var membership: [String: Any] { session.context["membership"] as? [String: Any] ?? [:] }
    private var isPlatformAdmin: Bool { session.context["is_platform_admin"] as? Bool == true }
    private var isManager: Bool {
        isPlatformAdmin || ["minister", "executive"].contains(nativeText(membership, "role"))
    }
    var body: some View {
        NativeCommunityTabWorkspace(isManager: isManager)
            // Retained screens never cross an actor, church or authorization-role
            // boundary. Core-consent closure removes this entire subtree at root.
            .id("\(session.sessionGeneration):\(nativeText(session.context["profile"] as? [String: Any] ?? [:], "id")):\(nativeText(membership, "organization_id")):\(nativeText(membership, "status")):\(nativeText(membership, "role")):\(isPlatformAdmin)")
    }
}

private struct NativeCommunityTabWorkspace: View {
    let isManager: Bool
    @State private var selectedTab: String
    init(isManager: Bool) {
        self.isManager = isManager
        _selectedTab = State(initialValue: "home")
    }
    var body: some View {
        // A selected-tab switch destroys @State/@StateObject on every hop.
        // System tab containers retain each screen and its own navigation stack,
        // while disappearance still cancels tasks and stops realtime subscriptions.
        TabView(selection: $selectedTab) {
            Tab("홈", systemImage: "house", value: "home") { tabRoot("home") { NativeMemberHomeView() } }
            Tab("모임", systemImage: "calendar", value: "events") { tabRoot("events") { NativeEventOperationsView() } }
            Tab("게시판", systemImage: "doc.text", value: "posts") { tabRoot("posts") { NativeFeedView() } }
            Tab("채팅", systemImage: "bubble.left", value: "chats") { tabRoot("chats") { NativeCommunityChatHubView() } }
            Tab("내 정보", systemImage: "person.crop.circle", value: "more") { tabRoot("more") { NativeMoreView(isManager: isManager) } }
        }
        // Let UITabBar own its actual safe area and keyboard transitions. An
        // inset outside TabView is not reliably propagated to retained stacks.
        .toolbarBackground(NativeCommunityChrome.canvas, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
        .tint(NativeCommunityChrome.accent)
    }
    private func tabRoot<Content: View>(_ id: String, @ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            content().environment(\.nativeTabActive, selectedTab == id)
            .toolbar {
                if isManager {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink { NativeManagementHubView() } label: {
                            Text("관리 화면").font(.caption.weight(.semibold)).frame(minHeight: 44)
                        }
                    }
                }
            }
        }
    }
}

struct NativeMoreView: View {
    let isManager: Bool
    @EnvironmentObject private var session: NativeSession
    var body: some View {
        let profile = session.context["profile"] as? [String: Any] ?? [:]
        let membership = session.context["membership"] as? [String: Any] ?? [:]
        return List {
            Section {
                NavigationLink { NativeProfileView() } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "person.crop.circle")
                            .font(.title2).foregroundStyle(NativeCommunityChrome.accent)
                            .frame(width: 52, height: 52)
                            .background(NativeCommunityChrome.canvas, in: Circle())
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(nativeText(profile, "display_name", fallback: "내 정보"))
                                .font(.headline.weight(.bold))
                            if !nativeText(membership, "organization_name").isEmpty {
                                Text(nativeText(membership, "organization_name"))
                                    .font(.subheadline).foregroundStyle(NativePalette.muted)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 8)
                    .frame(minHeight: 60)
                }
            }
            if isManager {
                Section("내 역할의 관리 도구") {
                NavigationLink { NativeManagementHubView() } label: { Label("관리 화면", systemImage: "person.badge.shield.checkmark").frame(minHeight: 44) }
                }
            }
            if !NativeReleaseScope.coreV1 { Section("공동체") {
                NavigationLink { NativeChurchSummaryView() } label: { Label("우리 교회", systemImage: "building.2") }
                NavigationLink { NativeOfficeHomeView() } label: { Label("임원실·조직도", systemImage: "person.3") }
                NavigationLink { NativeAILandingView() } label: { Label("AI 도우미", systemImage: "sparkles") }
                NavigationLink { NativeBibleReaderView() } label: { Label("성경 읽기", systemImage: "book") }
            }
            NativeExecutiveRecordLinks()
            }
            Section("내 계정") {
                NavigationLink { NativeProfileView() } label: { Label("내 정보·설정", systemImage: "person.crop.circle").frame(minHeight: 44) }
                NavigationLink { NativeChurchSummaryView() } label: { Label("내 소속 교회", systemImage: "building.2").frame(minHeight: 44) }
                NativeSignOutButton()
            }
            Section("화면 설정") {
                NativeAppearancePicker()
                Text("선택한 화면 모드는 이 기기에만 저장됩니다.").font(.footnote).foregroundStyle(NativePalette.muted)
            }
        }.listStyle(.insetGrouped).navigationTitle("내 정보").nativePageStyle()
            .tint(NativeCommunityChrome.accent)
    }
}

struct NativeOfficeHomeView: View {
    var body: some View {
        List {
            Section("조직·임원") {
                NavigationLink("조직도·명단·직책 이력") { NativeGovernanceView() }
                Text("직책과 기록 접근 권한은 조직·연도·업무 범위별로 서버에서 확인합니다.").font(.footnote).foregroundStyle(.secondary)
            }
            NativeExecutiveRecordLinks()
        }.navigationTitle("임원실").nativePageStyle()
    }
}

struct NativeFailureView: View {
    let message: String
    let retry: () -> Void
    var body: some View {
        VStack(spacing: 16) {
            ContentUnavailableView("정보를 불러오지 못했습니다", systemImage: "wifi.exclamationmark", description: Text(message))
            Button("다시 불러오기", action: retry).buttonStyle(.borderedProminent).frame(minHeight: 44)
        }.padding().accessibilityElement(children: .contain)
    }
}

struct NativeFeedView: View {
    var body: some View { NativeBoardFeedView() }
}

struct NativeProfileView: View {
    @EnvironmentObject private var session: NativeSession
    var body: some View {
        Form {
            Section("내 계정") {
                let profile = session.context["profile"] as? [String: Any] ?? [:]
                LabeledContent("이름", value: nativeText(profile, "display_name", fallback: "이름 미설정"))
                LabeledContent("접속 상태", value: "로그인됨")
            }
            if !NativeReleaseScope.coreV1 { Section("공동체") {
                NavigationLink("성경 본문 · 오프라인 읽기") { NativeBibleReaderView() }
                NavigationLink("조직·명단·직책 이력") { NativeGovernanceView() }
                NavigationLink("예배·행사·현장 운영") { NativeEventOperationsView() }
            }
            NativeExecutiveRecordLinks()
            }
            Section("계정·안전") {
                NavigationLink("내 소속 교회") { NativeChurchSummaryView() }
                NavigationLink("개인정보·알림·차단") { NativeAccountSettingsView() }
                NavigationLink("내 신고·조치·이의신청") { NativeMyReportsView() }
                NavigationLink("개인 통독·QT 동의 철회·삭제") { NativeFaithWithdrawalView() }
                NavigationLink("계정 삭제·예약 취소") { NativeAccountDeletionView() }
            }
            Section {
                Button("계정 다시 확인") { Task { await session.restore() } }
                NativeSignOutButton()
            }
        }.navigationTitle("내 정보").nativePageStyle()
    }
}

struct NativeSignOutButton: View {
    @EnvironmentObject private var session: NativeSession
    @State private var confirming = false
    var body: some View {
        Button(role: .destructive) { confirming = true } label: {
            Label(session.loading ? "로그아웃 중…" : "로그아웃", systemImage: "rectangle.portrait.and.arrow.right")
                .frame(minHeight: 44)
        }
        .disabled(session.loading)
        .confirmationDialog("로그아웃하시겠어요?", isPresented: $confirming, titleVisibility: .visible) {
            Button("로그아웃", role: .destructive) { Task { await session.signOut() } }
            Button("취소", role: .cancel) {}
        } message: {
            Text("이 기기에서 계정을 종료하고 로그인 화면으로 돌아갑니다.")
        }
        if let error = session.error, session.signedIn {
            Text(error).font(.footnote).foregroundStyle(NativePalette.muted)
        }
    }
}
