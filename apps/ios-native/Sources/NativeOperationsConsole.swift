import SwiftUI
import UniformTypeIdentifiers

private struct OperationsArchiveDocument: FileDocument {
 static var readableContentTypes: [UTType] { [.json] }
 var data: Data
 init(data: Data) { self.data = data }
 init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
 func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct NativeOperationsConsoleView: View {
 @EnvironmentObject private var session: NativeSession
 @State private var section = "overview"
 @State private var generation = UUID()
 @State private var query = ""
 @State private var status = ""
 @State private var reason = ""
 @State private var selectedID = ""
 @State private var output = ""
 @State private var cases: [[String: Any]] = []
 @State private var appeals: [[String: Any]] = []
 @State private var start = Date().addingTimeInterval(-86400)
 @State private var end = Date()
 @State private var offset = 0
 @State private var busy = false
 @State private var error: String?
 @State private var archive = OperationsArchiveDocument(data: Data())
 @State private var exporting = false
 @State private var importing = false
 private var actor: String {
  let id = nativeText(session.context["profile"] as? [String: Any] ?? [:], "id")
  return id.isEmpty ? "" : session.sessionGeneration.uuidString + id
 }
 private var allowed: Bool { session.signedIn && !session.consentRequired && !actor.isEmpty }
 var body: some View {
  Form {
   Section("운영 콘솔") {
    if !NativeReleaseScope.coreV1 { NavigationLink("채팅 진행·대화·증거 관리") { NativeWhisperLobbyView(operatorMode: true) } }
    Text("실제 집계만 표시합니다. 개별 회원 추적·임의 대화·비공개 신앙 기록은 조회하지 않습니다.")
    Picker("영역", selection: $section) { Text("사용량").tag("overview"); Text("신고·항소").tag("cases"); Text("감사").tag("audit") }.disabled(busy)
    TextField("사건 ID / 감사 작업 검색", text: $query)
    if section == "cases" { Picker("상태", selection: $status) { ForEach(["", "open", "reviewing", "resolved", "dismissed", "escalated"], id: \.self) { Text($0.isEmpty ? "전체" : $0).tag($0) } } }
    if section == "audit" { DatePicker("시작", selection: $start); DatePicker("종료", selection: $end) }
    Stepper("시작 위치 \(offset)", value: $offset, in: 0...100000, step: 100)
    Button("조회 / 새로고침") { Task { await load() } }.disabled(busy || !allowed)
    TextField("조사·조치 사유 (10–2000자)", text: $reason, axis: .vertical).lineLimit(3...8)
    Text("증거 조회·조치·내보내기는 최근 Google 인증이 필요합니다. 인증 요구 시 설정에서 Google 재인증 후 다시 요청하세요.").font(.caption)
    Button("Google 본인 확인") { Task { _ = await session.reauthenticateGoogle() } }.disabled(busy || !allowed)
   }
   if let error { Section { Text(error).foregroundStyle(.red) } }
   if busy { ProgressView() }
   if section == "cases" {
    Section("신고") {
     ForEach(Array(cases.enumerated()), id: \.offset) { _, row in
      Button("\(nativeText(row, "id")) · \(nativeText(row, "reason_code")) · \(nativeText(row, "status"))") {
       let id = nativeText(row, "id"); let request = generation; let owner = actor
       selectedID = ""; output = ""
       Task { await execute {
        let value = try await session.api.rpc("admin_operations_case", body: ["p_report_id": id, "p_reason": reason])
        if generation == request, actor == owner, allowed { selectedID = id }
        return value
       } }
      }.disabled(busy || reason.trimmingCharacters(in: .whitespacesAndNewlines).count < 10)
     }
    }
    if !selectedID.isEmpty {
     Section("선택 사건 조치") {
      ForEach(["warning_recorded", "content_hidden", "member_suspended", "no_action", "escalated_to_platform", "hold", "release_hold"], id: \.self) { action in
       Button(action) { Task { await execute { try await session.api.rpc("admin_operations_action", body: ["p_report_id": selectedID, "p_action": action, "p_reason": reason]) } } }.disabled(busy || reason.count < 10)
      }
     }
    }
    Section("대기 이의신청") {
     Text("인용은 재검토 결정 기록이며 기존 제재나 숨김을 자동 해제하지 않습니다. 필요한 정정 조치는 별도로 확인하세요.").font(.footnote)
     ForEach(Array(appeals.enumerated()), id: \.offset) { _, row in
      Text(nativeText(row, "reason"))
      ForEach(["accept_appeal", "reject_appeal"], id: \.self) { action in
       Button(action == "accept_appeal" ? "항소 인용" : "항소 기각") { Task { await execute { try await session.api.rpc("admin_operations_action", body: ["p_report_id": nativeText(row, "report_id"), "p_appeal_id": nativeText(row, "id"), "p_action": action, "p_reason": reason]) } } }.disabled(busy || reason.count < 10)
      }
     }
    }
   }
   Section("조회 결과") { Text(output.isEmpty ? "조회하면 결과와 수집 시간이 표시됩니다." : output).font(.system(.caption, design: .monospaced)).textSelection(.enabled) }
   if section == "audit" {
    Section("감사 아카이브") {
     Text("검색란에 정확한 감사 ID를 입력하면 사유·최근 Google 인증 확인 뒤 검증된 접속 출처만 조사합니다. 검증되지 않은 IP는 표시하지 않습니다.")
     Button("감사 건 접속 출처 조사") { Task { await execute { try await session.api.rpc("admin_operations_audit_provenance", body: ["p_audit_id": query, "p_reason": reason]) } } }.disabled(busy || reason.count < 10 || UUID(uuidString: query) == nil)
     Text("최대 31일·10,000건. 전체 데이터베이스 백업이 아닙니다. 무결성 검증은 보존 삭제를 허가하지 않습니다. 자동 로그 삭제는 하지 않습니다.")
     Button("체크섬 포함 JSON 저장") { Task { await execute {
      let owner = actor; let request = generation
      let result = try await session.api.rpc("admin_operations_export", body: ["p_from": start.ISO8601Format(), "p_to": end.ISO8601Format(), "p_reason": reason])
      guard owner == actor, allowed, generation == request else { throw CancellationError() }
      archive = OperationsArchiveDocument(data: try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])); exporting = true; return result
     } } }.disabled(busy || reason.count < 10)
     Button("저장 파일 무결성 검증") { importing = true }.disabled(busy)
    }
   }
  }.navigationTitle("운영·사건·감사").nativePageStyle()
   .onChange(of: actor) { _, _ in clear() }
   .onChange(of: session.consentRequired) { _, _ in clear() }
   .onChange(of: section) { _, _ in clear() }
   .fileExporter(isPresented: $exporting, document: archive, contentType: .json, defaultFilename: "jaegun-audit") { result in if case .failure(let failure) = result { error = failure.localizedDescription } }
   .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
    Task { await execute {
     let url = try result.get(); let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
     let data = try Data(contentsOf: url); guard data.count <= 10000000, let value = try JSONSerialization.jsonObject(with: data) as? [String: Any], let id = value["id"] as? String, let records = value["records"] as? [[String: Any]] else { throw NSError(domain: "Invalid archive", code: 1) }
     return try await session.api.rpc("admin_operations_verify_export", body: ["p_export_id": id, "p_records": records])
    } }
   }
 }
 @MainActor private func clear() { generation = UUID(); output = ""; cases = []; appeals = []; selectedID = ""; reason = ""; error = nil; archive = OperationsArchiveDocument(data: Data()); exporting = false; importing = false }
 @MainActor private func execute(_ operation: () async throws -> Any) async {
  guard allowed, !busy else { return }; let owner = actor; let request = generation; busy = true; error = nil
  defer { busy = false }
  do { let result = try await operation(); guard owner == actor, allowed, generation == request else { return }; let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]); output = String(decoding: data, as: UTF8.self) }
  catch { guard owner == actor, allowed, generation == request else { return }; self.error = error.localizedDescription }
 }
 @MainActor private func load() async {
  let owner = actor; let request = generation
  await execute {
   switch section {
   case "cases":
    let value = try await session.api.rpc("admin_operations_cases", body: ["p_query": query, "p_status": status, "p_offset": offset])
    if let value = value as? [String: Any], allowed, owner == actor, generation == request { cases = value["cases"] as? [[String: Any]] ?? []; appeals = value["appeals"] as? [[String: Any]] ?? [] }; return value
   case "audit": return try await session.api.rpc("admin_operations_audit", body: ["p_query": query, "p_from": start.ISO8601Format(), "p_to": end.ISO8601Format(), "p_offset": offset])
   default: return try await session.api.rpc("admin_operations_snapshot")
   }
  }
 }
}

private func nativeWhisperRows(_ value: Any?) -> [[String: Any]] { value as? [[String: Any]] ?? [] }

@MainActor private func nativeWhisperCall(_ session: NativeSession, action: String, game: String? = nil, room: String? = nil, payload: [String: Any] = [:]) async throws -> [String: Any] {
 let epoch = session.sessionGeneration
 let actor = nativeText(session.context["profile"] as? [String: Any] ?? [:], "id")
 guard session.signedIn, !session.consentRequired, UUID(uuidString: actor) != nil else { throw NativeAPIError.security("로그인 상태를 확인하세요.") }
 let result = try await session.api.rpc("game_whisper", body: ["p_action": action, "p_expected_actor_id": actor, "p_game_id": game as Any? ?? NSNull(), "p_room_id": room as Any? ?? NSNull(), "p_payload": payload])
 guard session.sessionGeneration == epoch, session.signedIn, !session.consentRequired, let data = result as? [String: Any] else { throw NativeAPIError.security("로그인 상태가 변경되었습니다.") }
 return data
}

struct NativeWhisperLobbyView: View {
 @EnvironmentObject private var session: NativeSession
 var operatorMode = false
 @State private var games: [[String: Any]] = []
 @State private var acknowledgements: Set<String> = []
 @State private var busy = false
 @State private var error: String?
 var body: some View {
  List {
   if operatorMode {
    NavigationLink("새 채팅 진행") { NativeWhisperCreateView() }
    Button("Google 본인 확인") { Task { _ = await session.reauthenticateGoogle() } }
   }
   Button("목록 새로고침") { Task { await load() } }.disabled(busy)
   if let error { Text(error).foregroundStyle(.red) }
   if busy { ProgressView() }
   if games.isEmpty && !busy && error == nil { Text("현재 참여할 채팅이 없습니다.") }
   ForEach(games.indices, id: \.self) { index in
    let game = games[index]
    let id = nativeText(game, "id")
    Section(nativeText(game, "title")) {
     Text(nativeText(game, "ppt_version")).font(.caption)
     if operatorMode {
      NavigationLink("매칭·대화·증거 관리") { NativeWhisperGameOperatorView(game: game) }
     } else if game["joined"] as? Bool == true {
      if let room = game["room_id"] as? String {
       NavigationLink("대화 열기") { NativeWhisperRoomView(gameID: id, roomID: room) }
      } else { Text("매칭을 기다리고 있습니다. 목록을 새로고침해 주세요.") }
     } else if nativeText(game, "status") == "active" {
      Text(nativeText(game, "notice")).font(.footnote)
      Toggle("PPT 설명을 듣고 열람 범위와 보존 기간을 확인했습니다.", isOn: Binding(get: { acknowledgements.contains(id) }, set: { if $0 { acknowledgements.insert(id) } else { acknowledgements.remove(id) } }))
      Button("설명 확인 후 참여") {
       Task {
        guard !busy else { return }; busy = true; error = nil
        do { _ = try await nativeWhisperCall(session, action: "join", game: id, payload: ["accepted":true,"ppt_version":nativeText(game,"ppt_version"),"notice":nativeText(game,"notice")]); busy = false; await load() }
        catch { self.error = "참여하지 못했습니다. PPT 설명 확인과 교회 소속을 확인하세요."; busy = false }
       }
      }.disabled(!acknowledgements.contains(id) || busy)
     }
    }
   }
  }.navigationTitle(operatorMode ? "채팅 진행 관리" : "채팅").nativePageStyle()
   .task { await load() }.refreshable { await load() }
   .onChange(of: session.sessionGeneration) { _, _ in games = []; acknowledgements = [] }
 }
 @MainActor private func load() async {
  guard !busy else { return }; busy = true; error = nil
  defer { busy = false }
  do { let value = try await nativeWhisperCall(session, action: operatorMode ? "operator_list" : "list"); games = nativeWhisperRows(value["games"]) }
  catch { games = []; self.error = "채팅 목록을 불러오지 못했습니다. 서버 연결과 로그인 상태를 확인하세요." }
 }
}

struct NativeWhisperCreateView: View {
 @EnvironmentObject private var session: NativeSession
 @Environment(\.dismiss) private var dismiss
 @State private var title = ""
 @State private var version = ""
 @State private var organization = ""
 @State private var directory: [[String: Any]] = []
 @State private var explained = false
 @State private var requestID = UUID()
 @State private var busy = false
 @State private var error: String?
 var body: some View {
  Form {
   TextField("진행 이름", text: $title)
   TextField("PPT 제목·버전", text: $version)
   Picker("소속 교회", selection: $organization) {
    Text("선택").tag("")
    ForEach(directory.indices, id: \.self) { i in Text(nativeText(directory[i],"display_name")).tag(nativeText(directory[i],"id")) }
   }
   Toggle("참여 전에 진행자 열람 범위와 삭제 메시지 30일 보존을 PPT로 설명하겠습니다.", isOn: $explained)
   Button("Google 본인 확인") { Task { _ = await session.reauthenticateGoogle() } }.disabled(busy)
   Button("진행 개설") {
    Task {
     guard !busy else { return }; busy = true; error = nil; defer { busy = false }
     do {
      _ = try await nativeWhisperCall(session, action: "create", game: requestID.uuidString, payload: ["title":title,"ppt_version":version,"organization_id":organization,"ppt_explained":explained])
      dismiss()
     } catch { self.error = "개설하지 못했습니다. 활성 교회·PPT 설정·최근 Google 인증을 확인하세요." }
    }
   }.disabled(busy || !explained || title.trimmingCharacters(in:.whitespacesAndNewlines).count < 2 || version.trimmingCharacters(in:.whitespacesAndNewlines).count < 2 || organization.isEmpty)
   if let error { Text(error).foregroundStyle(.red) }
  }.navigationTitle("새 채팅 진행").nativePageStyle()
   .task {
    let epoch = session.sessionGeneration
    do {
     let values = try await session.api.rows("public_organization_directory", query:"select=id,display_name&order=display_name")
     if epoch == session.sessionGeneration { directory = values; organization = nativeText(session.context["membership"] as? [String:Any] ?? [:],"organization_id") }
    } catch { self.error = "교회 목록을 불러오지 못했습니다." }
   }
 }
}

struct NativeWhisperGameOperatorView: View {
 @EnvironmentObject private var session: NativeSession
 let game: [String: Any]
 @State private var rooms: [[String:Any]] = []
 @State private var busy = false
 @State private var error: String?
 @State private var confirmClose = false
 var body: some View {
  List {
   Button("Google 본인 확인") { Task { _ = await session.reauthenticateGoogle() } }
   Button("대기자 랜덤 매칭") { Task { await command("match") } }.disabled(busy || nativeText(game,"status") != "active")
   Button("매칭·증거 현황 새로고침") { Task { await command("operator_rooms") } }.disabled(busy)
   Button("진행 종료", role:.destructive) { confirmClose = true }.disabled(busy)
   if let error { Text(error).foregroundStyle(.red) }
   ForEach(rooms.indices,id:\.self) { i in
    Section {
     ForEach(nativeWhisperRows(rooms[i]["players"]).indices,id:\.self) { p in
      let player = nativeWhisperRows(rooms[i]["players"])[p]
      Text("\(nativeText(player,"name")) · 증거 \((player["clue_count"] as? NSNumber)?.intValue ?? 0)개")
     }
     NavigationLink("대화·증거 확인") { NativeWhisperRoomView(gameID:nativeText(game,"id"),roomID:nativeText(rooms[i],"id"),operatorMode:true) }
    }
   }
  }.navigationTitle(nativeText(game,"title")).nativePageStyle()
   .confirmationDialog("종료하면 새 대화와 증거 제출이 차단됩니다.",isPresented:$confirmClose,titleVisibility:.visible) {
    Button("진행 종료",role:.destructive) { Task { await command("close") } }
   }
   .onChange(of:session.sessionGeneration) { _,_ in rooms = [] }
 }
 @MainActor private func command(_ action:String) async {
  guard !busy else { return }; busy = true; error = nil; defer { busy = false }
  do { let value = try await nativeWhisperCall(session,action:action,game:nativeText(game,"id")); rooms = nativeWhisperRows(value["rooms"]); if action=="match" { error = "새 매칭 \((value["pairs_created"] as? NSNumber)?.intValue ?? 0)쌍입니다. 현황을 새로고침하세요." } }
  catch { rooms = []; self.error = "처리하지 못했습니다. 최근 Google 인증과 진행자 권한을 확인하세요." }
 }
}

struct NativeWhisperRoomView: View {
 @EnvironmentObject private var session: NativeSession
 @Environment(\.scenePhase) private var phase
 let gameID: String
 let roomID: String
 var operatorMode = false
 @State private var snapshot: [String:Any] = [:]
 @State private var draft = ""
 @State private var reason = ""
 @State private var clue = ""
 @State private var pendingMessage: [String:Any]?
 @State private var pendingClue: [String:Any]?
 @State private var files: [URL] = []
 @State private var uploaded: [NativeMediaAttachment] = []
 @State private var mediaService: NativeMediaService?
 @State private var preparingFiles = false
 @State private var pickerRevision = UUID()
 @State private var busy = false
 @State private var error: String?
 @State private var generation = UUID()
 @State private var readID = UUID()
 @State private var ttl: Double = 0
 @State private var scrollRequest = UUID()
 @State private var hasOlder = false
 @State private var history = false
 private var actor: String { nativeText(session.context["profile"] as? [String:Any] ?? [:],"id") }
 private var messages: [[String:Any]] { nativeWhisperRows(snapshot["messages"]) }
 var body: some View {
  VStack(spacing:0) {
   if operatorMode {
    TextField("열람 사유 (10–2000자)",text:$reason,axis:.vertical).padding(12)
     .onChange(of:reason) { _,_ in snapshot = [:] }
    Button("사유 기록 후 대화 확인") { Task { await load() } }.disabled(busy || reason.trimmingCharacters(in:.whitespacesAndNewlines).count < 10)
   }
   if let error { Text(error).font(.footnote).foregroundStyle(.red).padding(8) }
   NativeChatMessageList(scrollRequest:scrollRequest,refresh:{ await load() }) {
    if hasOlder { Button("이전 대화 더 보기") { Task { await load(older:true) } }.disabled(busy) }
    if messages.isEmpty { Text(operatorMode ? "사유를 입력하고 대화를 확인하세요." : "아직 메시지가 없습니다.").foregroundStyle(.secondary) }
    ForEach(messages.indices,id:\.self) { i in
     let message = messages[i]
     VStack(alignment:.leading,spacing:8) {
      Text(nativeText(message,"sender_id")==actor ? "나" : nativeText(nativeWhisperRows(snapshot["players"]).first { nativeText($0,"id")==nativeText(message,"sender_id") } ?? [:],"name",fallback:"참여자")).font(.caption)
      Text(message["deleted"] as? Bool == true && (!operatorMode || message["body"] as? String == nil) ? "삭제된 메시지입니다." : nativeText(message,"body")).textSelection(.enabled)
      ForEach(nativeWhisperRows(message["attachments"]).indices,id:\.self) { index in
       let item = nativeWhisperRows(message["attachments"])[index]
       NativeMediaView(path:nativeText(item,"path"),kind:nativeText(item,"kind"))
        .accessibilityLabel(nativeText(item,"fileName",fallback:"첨부 미디어"))
      }
      if !operatorMode && nativeText(message,"sender_id")==actor && message["deleted"] as? Bool != true {
       Button("삭제",role:.destructive) { Task { await mutate("delete",payload:["id":nativeText(message,"id")]) } }.disabled(busy)
      }
     }.padding(.vertical,6)
    }
    if operatorMode {
     ForEach(nativeWhisperRows(snapshot["clues"]).indices,id:\.self) { i in
      Text("제출 증거: " + nativeText(nativeWhisperRows(snapshot["clues"])[i],"body"))
     }
    }
   }
  }.safeAreaInset(edge:.bottom,spacing:0) {
   if !operatorMode {
    VStack(spacing:8) {
     NativeMediaPicker(files:$files,maximum:4,onLoadingChange:{ preparingFiles = $0 })
      .id(pickerRevision).disabled(busy || pendingMessage != nil || nativeText(snapshot,"status") != "active")
     if busy { ProgressView("전송 결과 확인 중") }
     HStack {
      TextField("메시지",text:$draft,axis:.vertical).lineLimit(1...5).textFieldStyle(.roundedBorder).disabled(pendingMessage != nil)
      Button(pendingMessage == nil ? "전송" : "결과 확인") { Task { await send() } }.frame(minHeight:44).disabled(busy || preparingFiles || (draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && files.isEmpty) || nativeText(snapshot,"status") != "active")
     }
     DisclosureGroup("증거 제출") {
      TextField("증거 내용",text:$clue,axis:.vertical).disabled(pendingClue != nil)
      Button(pendingClue == nil ? "증거 제출" : "제출 결과 확인") {
       Task {
        pendingClue = pendingClue ?? ["id":UUID().uuidString,"body":clue.trimmingCharacters(in:.whitespacesAndNewlines)]
        if await mutate("clue",payload:pendingClue ?? [:]) { pendingClue = nil; clue = "" }
       }
      }.disabled(busy || clue.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || nativeText(snapshot,"status") != "active")
     }
    }.padding(12).background(.bar)
   }
  }.navigationTitle("채팅").nativePageStyle().toolbar(.hidden,for:.tabBar)
   .toolbar { Button("새로고침") { Task { await load() } }.disabled(busy || (operatorMode && reason.count<10)) }
   .task(id:phase) {
    guard phase == .active, !operatorMode else { return }
    await load(); scrollRequest = UUID()
    while !Task.isCancelled {
     do { try await Task.sleep(nanoseconds:15_000_000_000) } catch { return }
     if !history { await load() }
    }
   }
   .task(id:readID) {
    guard operatorMode, !snapshot.isEmpty else { return }
    let id=readID
    do { try await Task.sleep(nanoseconds:UInt64(max(0,min(ttl,60))*1_000_000_000)) } catch { return }
    if readID==id { snapshot = [:] }
   }
   .onChange(of:phase) { _,value in if value != .active { generation = UUID(); snapshot = [:]; busy=false; mediaService?.clearSignedURLs() } }
   .onChange(of:collaborationIdentity(session)) { _,_ in generation = UUID(); snapshot=[:]; busy=false; draft=""; clue=""; pendingMessage=nil; pendingClue=nil; clearMedia() }
   .onChange(of:session.sessionGeneration) { _,_ in generation = UUID(); snapshot = [:]; draft = ""; clue = ""; pendingMessage = nil; pendingClue = nil; clearMedia() }
   .onDisappear { generation = UUID(); snapshot = [:]; clearMedia() }
 }
 @MainActor private func load(older:Bool=false) async {
  guard !busy, phase == .active else { return }; busy = true; error = nil; let epoch=generation; defer { busy = false }
  var payload:[String:Any]=["reason":reason]
  if older, let seq=messages.first?["seq"] { payload["before_seq"]=seq }
  do {
   var value=try await nativeWhisperCall(session,action:operatorMode ? "operator_read" : "read",game:gameID,room:roomID,payload:payload)
   guard epoch==generation, phase == .active else { return }
   let incoming=nativeWhisperRows(value["messages"]); hasOlder=incoming.count==100; history=older
   if older { var seen=Set<String>(); value["messages"]=(incoming+messages).filter { seen.insert(nativeText($0,"id")).inserted } }
   snapshot=value; ttl=(value["view_ttl_seconds"] as? NSNumber)?.doubleValue ?? 0; readID=UUID()
  } catch { if epoch==generation { snapshot=[:]; self.error="조회하지 못했습니다. 로그인·참여 상태·진행자 인증을 확인하세요." } }
 }
 @MainActor @discardableResult private func mutate(_ action:String,payload:[String:Any]) async -> Bool {
  guard !busy, phase == .active else { return false }; busy=true; error=nil
  do { _ = try await nativeWhisperCall(session,action:action,game:gameID,room:roomID,payload:payload); busy=false; await load(); return true }
  catch {
   if let failure = error as? NativeAPIError {
    var rejected = false
    switch failure {
    case .response(let status): rejected = (400..<500).contains(status)
    case .service, .security, .faithQuota, .sessionExpired: rejected = true
    case .invalidData: break
    }
    if rejected { if action == "send" { pendingMessage = nil }; if action == "clue" { pendingClue = nil } }
   }
   busy=false; self.error="처리 결과를 확인하지 못했습니다. 동일한 작업으로 다시 확인해 주세요."; return false
  }
 }
 @MainActor private func send() async {
  guard !busy, !preparingFiles, let identity = NativeBoardIdentity.capture(session), nativeText(snapshot,"organization_id").lowercased()==identity.organizationID else { return }
  let epoch=generation
  pendingMessage=pendingMessage ?? ["id":UUID().uuidString,"body":draft.trimmingCharacters(in:.whitespacesAndNewlines)]
  busy=true; error=nil
  do {
   if mediaService == nil { mediaService=NativeMediaService(session:session) }
   guard let mediaService else { throw NativeAPIError.invalidData }
   for file in files.dropFirst(uploaded.count) {
    let item=try await mediaService.upload(fileURL:file,purpose:"whisper",targetID:roomID,organizationID:identity.organizationID)
    guard epoch==generation, NativeBoardIdentity.capture(session)==identity, phase == .active else { return }
    uploaded.append(item)
   }
   guard epoch==generation, NativeBoardIdentity.capture(session)==identity, phase == .active else { return }
   pendingMessage?["attachments"]=uploaded.map(\.channelPayload)
   busy=false
   if await mutate("send",payload:pendingMessage ?? [:]) { pendingMessage=nil; draft=""; clearMedia(); scrollRequest=UUID() }
  } catch {
   guard epoch==generation, NativeBoardIdentity.capture(session)==identity else { return }
   busy=false; self.error="\(error.localizedDescription) 첨부와 요청은 유지됩니다. 결과 확인으로 다시 시도하세요."
  }
 }
 @MainActor private func clearMedia() {
  mediaService?.clear(); mediaService=nil; uploaded=[]
  files.forEach { try? FileManager.default.removeItem(at:$0) }; files=[]; preparingFiles=false; pickerRevision=UUID()
 }
}

struct NativeOperationsAppealView: View {
 @EnvironmentObject private var session: NativeSession
 let reportID: String
 @State private var reason = ""
 @State private var message = ""
 @State private var busy = false
 @State private var submitted = false
 var body: some View {
  Form {
   Text("신고자 또는 해당 제재 당사자만 항소할 수 있습니다.")
   TextField("항소 사유 (10–2000자)", text: $reason, axis: .vertical)
   Button("항소 제출") { Task {
    guard !busy, !submitted, session.signedIn else { return }; let owner = session.sessionGeneration; busy = true; defer { busy = false }
    do {
     _ = try await session.api.rpc("operations_submit_appeal", body: ["p_report_id": reportID, "p_reason": reason.trimmingCharacters(in: .whitespacesAndNewlines)])
     guard owner == session.sessionGeneration, session.signedIn else { return }
     message = "이의신청을 제출했습니다. 내 신고·제재에서 처리 상태를 확인하세요."; reason = ""; submitted = true
    } catch { guard owner == session.sessionGeneration, session.signedIn else { return }; message = error.localizedDescription }
   } }.disabled(busy || submitted || !session.signedIn || reason.trimmingCharacters(in: .whitespacesAndNewlines).count < 10 || reason.count > 2000)
   Text(message)
  }.navigationTitle("신고·제재 이의신청")
   .onChange(of: session.sessionGeneration) { _, _ in reason = ""; message = ""; submitted = false }
 }
}

struct NativeMyReportsView: View {
 @EnvironmentObject private var session: NativeSession
 @State private var rows: [[String: Any]] = []
 @State private var error: String?
 @State private var offset = 0
 private var actor: String { nativeText(session.context["profile"] as? [String: Any] ?? [:], "id") }
 var body: some View {
  List {
   Text("본인이 신고했거나 제재 당사자인 사건만 표시합니다. 동의 갱신 전에도 권리 행사를 위한 최소 조회·항소가 가능합니다.")
   if let error { Text(error).foregroundStyle(.red) }
   ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
    VStack(alignment: .leading) {
     Text("\(nativeText(row, "reason_code")) · \(nativeText(row, "status"))")
     Text(nativeText(row, "resolution_note"))
     if let appeal = row["appeal"] as? [String: Any] {
      Text("항소: \(nativeText(appeal, "status")) · \(nativeText(appeal, "decision"))")
      if nativeText(appeal, "status") != "pending" { NavigationLink("항소 제출") { NativeOperationsAppealView(reportID: nativeText(row, "id")) } }
     } else { NavigationLink("항소 제출") { NativeOperationsAppealView(reportID: nativeText(row, "id")) } }
    }
   }
   HStack {
    Button("이전") { offset = max(0, offset - 100) }.disabled(offset == 0)
    Button("다음") { offset += 100 }.disabled(rows.count < 100)
   }
  }.navigationTitle("내 신고·제재")
   .task(id: "\(actor)-\(offset)") { await load() }
   .refreshable { await load() }
   .onChange(of: actor) { _, _ in rows = []; error = nil }
 }
 @MainActor private func load() async {
  let owner = actor; rows = []; error = nil
  guard session.signedIn, !owner.isEmpty else { return }
  do {
   let result = try await session.api.rpc("operations_my_reports", body: ["p_offset": offset]) as? [[String: Any]] ?? []
   guard owner == actor, session.signedIn else { return }; rows = result
  } catch { guard owner == actor else { return }; self.error = error.localizedDescription }
 }
}
