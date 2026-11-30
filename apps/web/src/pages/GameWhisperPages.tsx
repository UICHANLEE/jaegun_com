import { useEffect, useRef, useState, type FormEvent } from 'react';
import { Link, useLocation, useParams } from 'react-router-dom';
import { useAppData } from '../data/AppDataProvider';
import { supabase } from '../data/supabase';
import { uploadCommunityFile, validateMediaFile } from '../data/mediaUpload';
import { ProtectedImage } from '../components/ProtectedImage';
import { ProtectedVideo } from '../components/ProtectedVideo';
import './game-whisper.css';

type Row = Record<string, unknown>;
const rows = (value: unknown): Row[] => Array.isArray(value) ? value.filter(x => x && typeof x === 'object') : [];
const text = (value: unknown) => typeof value === 'string' ? value : '';
function failure(error: unknown) {
  const message = String((error as { message?: string })?.message ?? '');
  if (message.includes('recent_google')) return 'Google 본인 확인 후 다시 실행하세요.';
  if (message.includes('ppt')) return '참여 전 PPT 설명과 확인 항목을 확인하세요.';
  if (message.includes('schema cache') || message.includes('PGRST202')) return '채팅 서버 연결이 준비되지 않았습니다.';
  if (message.includes('closed')) return '종료된 채팅입니다. 새 메시지를 보낼 수 없습니다.';
  if (message.includes('conflict')) return '작업 정보가 달라졌습니다. 결과를 새로고침해 확인하세요.';
  return '요청을 완료하지 못했습니다. 연결·참여 상태·권한을 확인하고 다시 시도하세요.';
}
function useWhisper(actorId: string) {
  const [error, setError] = useState(''), [busy, setBusy] = useState(false);
  const working = useRef(false), alive = useRef(true);
  const rejected = useRef(false);
  useEffect(() => { alive.current = true; return () => { alive.current = false; }; }, []);
  async function run(action: string, game?: string, room?: string, payload: Row = {}): Promise<Row | null> {
    if (working.current || !supabase) return null;
    working.current = true; rejected.current = false; setBusy(true); setError('');
    try {
      const response = await supabase.rpc('game_whisper', { p_action: action, p_expected_actor_id: actorId, p_game_id: game ?? null, p_room_id: room ?? null, p_payload: payload });
      if (response.error) throw response.error;
      return alive.current ? response.data as Row : null;
    } catch (reason) { rejected.current = typeof (reason as { code?: unknown })?.code === 'string' && /^(?:[0-9A-Z]{5}|PGRST\d+)$/.test(String((reason as { code: string }).code)); if (alive.current) setError(failure(reason)); return null; }
    finally { working.current = false; if (alive.current) setBusy(false); }
  }
  return { run, error, busy, rejected };
}
function Gate({ operator = false, room = false }: { operator?: boolean; room?: boolean }) {
  const app = useAppData();
  const location = useLocation();
  const id = app.viewer?.profile.id;
  if (!id || app.mode !== 'supabase' || app.consentGateOpen !== true) return <div className="page"><Link to="/app/chats">채팅으로</Link><p role="status">실제 계정으로 로그인하고 필수 동의를 확인해 주세요. 데모에서는 채팅을 생성하지 않습니다.</p></div>;
  const identity = JSON.stringify([id, app.viewer?.profile.globalRole, app.viewer?.membership?.id, app.viewer?.membership?.role, app.viewer?.membership?.status, app.consentGateOpen, app.mode, location.pathname]);
  return room ? <WhisperRoom key={identity} actorId={id} operator={operator} /> : <WhisperLobby key={identity} actorId={id} operator={operator} />;
}
export function GameWhisperLobbyPage() { return <Gate />; }
export function GameWhisperRoomPage() { return <Gate room />; }
export function GameWhisperOperatorPage() { return <Gate operator />; }
export function GameWhisperOperatorRoomPage() { return <Gate operator room />; }

function WhisperLobby({ actorId, operator }: { actorId: string; operator: boolean }) {
  const { organizations, viewer } = useAppData();
  const { run, busy, error } = useWhisper(actorId);
  const [games, setGames] = useState<Row[]>([]), [accepted, setAccepted] = useState<Record<string, boolean>>({});
  const [title, setTitle] = useState(''), [version, setVersion] = useState(''), [explained, setExplained] = useState(false);
  const [organization, setOrganization] = useState(viewer?.membership?.organizationId ?? '');
  const [notice, setNotice] = useState('');
  const createId = useRef(crypto.randomUUID());
  async function load() { const value = await run(operator ? 'operator_list' : 'list'); setGames(value ? rows(value.games) : []); }
  useEffect(() => { void load(); }, []);
  async function create(event: FormEvent) {
    event.preventDefault();
    const value = await run('create', createId.current, undefined, { title, ppt_version: version, organization_id: organization, ppt_explained: explained });
    if (value) { createId.current = crypto.randomUUID(); setTitle(''); setVersion(''); setExplained(false); await load(); }
  }
  return <div className="page whisper-lobby">
    <Link to={operator ? '/manage/operations' : '/app/chats'}>이전 화면</Link>
    <h1>{operator ? '채팅 진행 관리' : '채팅'}</h1>
    {operator ? <form className="channel-form" onSubmit={create}>
      <h2>새 채팅 진행</h2><label>진행 이름<input maxLength={80} minLength={2} required value={title} onChange={e => setTitle(e.target.value)} /></label>
      <label>소속 교회<select required value={organization} onChange={e => setOrganization(e.target.value)}><option value="">선택</option>{organizations.filter(o => o.status === 'active').map(o => <option key={o.id} value={o.id}>{o.name}</option>)}</select></label>
      <label>PPT 제목·버전<input required minLength={2} maxLength={120} value={version} onChange={e => setVersion(e.target.value)} /></label>
      <label><input type="checkbox" checked={explained} onChange={e => setExplained(e.target.checked)} />참여 전에 진행자 열람 범위와 삭제 메시지 30일 보존을 PPT로 설명하겠습니다.</label>
      <button className="button button--primary" disabled={busy || !explained || !organization || title.trim().length < 2 || version.trim().length < 2}>진행 개설</button>
    </form> : null}
    <button className="button button--secondary" type="button" disabled={busy} onClick={() => void load()}>목록 새로고침</button>
    {error ? <p role="alert">{error}</p> : null}{notice ? <p role="status">{notice}</p> : null}
    {!busy && !error && games.length === 0 ? <p>현재 참여할 채팅이 없습니다.</p> : null}
    {games.map(game => <WhisperGame key={text(game.id)} game={game} operator={operator} busy={busy} accepted={accepted[text(game.id)] === true}
      onAccept={value => setAccepted(previous => ({ ...previous, [text(game.id)]: value }))}
      onAction={async action => { const value = await run(action, text(game.id), undefined, { accepted: true, ppt_version: game.ppt_version, notice: game.notice }); if (value) { setNotice(action === 'match' ? `새 매칭 ${value.pairs_created}쌍 · 대기 ${value.waiting}명` : '처리했습니다.'); await load(); } }}
      loadRooms={async () => run('operator_rooms', text(game.id))} />)}
  </div>;
}
function WhisperGame({ game, operator, busy, accepted, onAccept, onAction, loadRooms }: { game: Row; operator: boolean; busy: boolean; accepted: boolean; onAccept: (value: boolean) => void; onAction: (action: string) => Promise<void>; loadRooms: () => Promise<Row | null> }) {
  const [rooms, setRooms] = useState<Row[]>([]);
  return <section className="whisper-game"><h2>{text(game.title)}</h2><p>{text(game.status) === 'closed' ? '종료' : '진행 중'} · {text(game.ppt_version)}</p>
    {operator ? <><Link to="/app/security">Google 본인 확인</Link><div className="whisper-actions">
      <button disabled={busy || game.status !== 'active'} onClick={() => void onAction('match')}>대기자 랜덤 매칭</button>
      <button disabled={busy} onClick={async () => { const value = await loadRooms(); setRooms(value ? rows(value.rooms) : []); }}>매칭·증거 현황 조회</button>
      <button disabled={busy || game.status !== 'active'} onClick={() => { if (window.confirm('진행을 종료하면 새 대화·증거 제출이 차단됩니다. 종료할까요?')) void onAction('close'); }}>진행 종료</button>
    </div>{rooms.map(room => <div key={text(room.id)}><p>{rows(room.players).map(p => `${text(p.name)} · 증거 ${p.clue_count}개`).join(' / ')} · 메시지 {Number(room.message_count)}개</p><Link to={`/manage/whispers/${game.id}/${room.id}`}>대화·증거 확인</Link></div>)}</>
    : game.joined === true ? <>{game.room_id ? <Link className="button button--primary" to={`/app/chats/whispers/${game.id}/${game.room_id}`}>대화 열기</Link> : <p>매칭을 기다리고 있습니다. 목록을 새로고침해 주세요.</p>}<button disabled={busy} onClick={() => { if (window.confirm('나가면 이 진행에 다시 참여할 수 없습니다. 나갈까요?')) void onAction('leave'); }}>참여 종료</button></>
    : game.status === 'active' ? <><p>{text(game.notice)}</p><label><input type="checkbox" checked={accepted} onChange={e => onAccept(e.target.checked)} />이 PPT 설명을 듣고 열람 범위·보존 기간을 확인했습니다.</label><button disabled={busy || !accepted} onClick={() => void onAction('join')}>설명 확인 후 참여</button></> : null}
  </section>;
}

function WhisperRoom({ actorId, operator }: { actorId: string; operator: boolean }) {
  const { gameId, roomId } = useParams();
  const { run, busy, error, rejected } = useWhisper(actorId);
  const [snapshot, setSnapshot] = useState<Row | null>(null), [draft, setDraft] = useState(''), [reason, setReason] = useState(''), [clue, setClue] = useState('');
  const [scrollKey, setScrollKey] = useState(0);
  const [hasOlder, setHasOlder] = useState(false);
  const [files, setFiles] = useState<File[]>([]), [uploading, setUploading] = useState(false), [uploadError, setUploadError] = useState(''), [progress, setProgress] = useState(0);
  const sending = useRef(false), uploadController = useRef<AbortController | null>(null);
  const bottom = useRef<HTMLDivElement>(null), operation = useRef<{ id: string; body: string; files: File[]; objectIds: string[]; attachments: Row[] } | null>(null), expiry = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  const clueOperation = useRef<{ id: string; body: string } | null>(null), history = useRef(false), visibilityEpoch = useRef(0);
  const messages = rows(snapshot?.messages);
  async function load(older = false) {
    if (document.hidden || !gameId || !roomId) return;
    const epoch = visibilityEpoch.current;
    const before = older && messages.length ? messages[0].seq : undefined;
    const value = await run(operator ? 'operator_read' : 'read', gameId, roomId, { reason, ...(before ? { before_seq: before } : {}) });
    if (document.hidden || epoch !== visibilityEpoch.current) return;
    if (!value) { setSnapshot(null); return; }
    setSnapshot(previous => older && previous ? { ...value, messages: [...rows(value.messages), ...rows(previous.messages)].filter((m, i, all) => all.findIndex(x => x.id === m.id) === i) } : value);
    history.current = older; setHasOlder(rows(value.messages).length === 100);
    if (operator) { clearTimeout(expiry.current); expiry.current = setTimeout(() => setSnapshot(null), Math.max(0,Math.min(60,Number(value.view_ttl_seconds)||0))*1000); }
  }
  useEffect(() => {
    if (!operator) void load().then(() => setScrollKey(n => n + 1));
    const hide = () => { if (document.hidden) { visibilityEpoch.current++; setSnapshot(null); } };
    const timer = operator ? undefined : setInterval(() => { if (!document.hidden && !history.current && !sending.current) void load(); }, 15000);
    document.addEventListener('visibilitychange', hide);
    return () => { uploadController.current?.abort(); clearInterval(timer); clearTimeout(expiry.current); document.removeEventListener('visibilitychange', hide); };
  }, [gameId, roomId, operator]);
  useEffect(() => { bottom.current?.scrollIntoView?.({ block: 'end' }); }, [scrollKey]);
  async function send(event: FormEvent) {
    event.preventDefault(); if ((!draft.trim() && !files.length) || busy || sending.current || !roomId || !snapshot?.organization_id) return;
    sending.current = true; setUploading(true); setUploadError('');
    const controller = new AbortController(); uploadController.current = controller;
    if (!operation.current) operation.current = { id: crypto.randomUUID(), body: draft.trim(), files: [...files], objectIds: files.map(() => crypto.randomUUID()), attachments: [] };
    const pending = operation.current;
    try {
      for (let i = pending.attachments.length; i < pending.files.length; i++) {
        const item = await uploadCommunityFile(pending.files[i], { purpose: 'whisper', targetId: roomId, organizationId: text(snapshot.organization_id), objectId: pending.objectIds[i], signal: controller.signal }, value => { if (!controller.signal.aborted) setProgress((i + value) / pending.files.length); });
        pending.attachments.push({ id: pending.objectIds[i], path: item.path, kind: item.kind, mimeType: item.mimeType, byteSize: item.byteSize, fileName: pending.files[i].name });
      }
      if (controller.signal.aborted) return;
      const result = await run('send', gameId, roomId, { id: pending.id, body: pending.body, attachments: pending.attachments });
      if (controller.signal.aborted) return;
      if (!result && rejected.current) operation.current = null;
      if (result) { operation.current = null; setDraft(''); setFiles([]); setProgress(0); await load(); setScrollKey(n => n + 1); }
    } catch (failure) {
      if (!controller.signal.aborted) setUploadError(failure instanceof Error ? failure.message : '첨부를 전송하지 못했습니다. 같은 요청으로 다시 시도해 주세요.');
    } finally { sending.current = false; if (!controller.signal.aborted) setUploading(false); }
  }
  return <div className="conversation-page whisper-conversation">
    <header className="conversation-header"><Link className="button button--secondary" to={operator ? '/manage/whispers' : '/app/chats/whispers'}>이전</Link><h1>채팅</h1><button disabled={busy || (operator && reason.trim().length < 10)} onClick={() => void load()}>새로고침</button></header>
    {operator ? <label className="whisper-review-reason">열람 사유<input minLength={10} maxLength={2000} value={reason} onChange={e => { setReason(e.target.value); setSnapshot(null); }} /><Link to="/app/security">Google 본인 확인</Link></label> : null}
    {error || uploadError ? <p role="alert">{uploadError || error}</p> : null}
    <section className="message-stream" aria-label="채팅 대화">
      {hasOlder ? <button disabled={busy} onClick={() => void load(true)}>이전 대화 더 보기</button> : null}
      {!snapshot ? <p>{operator ? '열람 사유를 입력하고 새로고침하세요.' : '새로고침해 대화를 확인하세요.'}</p> : messages.length === 0 ? <p>아직 메시지가 없습니다.</p> : null}
      {messages.map(m => <article className={`whisper-message${m.sender_id === actorId ? ' whisper-message--mine' : ''}`} key={text(m.id)}>
        <small>{m.sender_id === actorId ? '나' : text(rows(snapshot?.players).find(p => p.id === m.sender_id)?.name) || '참여자'} · {new Date(text(m.created_at)).toLocaleString()}</small>
        <p>{m.deleted === true && (!operator || !m.body) ? '삭제된 메시지입니다.' : text(m.body)}</p>
        {rows(m.attachments).map(file => <WhisperMedia key={text(file.id)} file={file} />)}
        {operator && m.deleted === true && m.body ? <small>30일 보존 중인 삭제 증거</small> : null}
        {!operator && m.sender_id === actorId && m.deleted !== true ? <button disabled={busy} onClick={async () => { const value = await run('delete', gameId, roomId, { id: m.id }); if (value) await load(); }}>삭제</button> : null}
      </article>)}
      {operator && rows(snapshot?.clues).length ? <section><h2>제출 증거</h2>{rows(snapshot?.clues).map(c => <p key={text(c.id)}>{text(c.body)}</p>)}</section> : null}<div ref={bottom} />
    </section>
    {!operator ? <footer className="message-composer whisper-composer">
      <label>사진·영상 첨부 (최대 4개)<input aria-label="사진·영상 첨부" type="file" multiple accept="image/jpeg,image/png,image/webp,image/avif,image/heic,image/heif,video/mp4,video/quicktime,video/webm" disabled={busy || uploading || !!operation.current || snapshot?.status !== 'active'} onChange={e => {
        const next = Array.from(e.target.files ?? []); e.currentTarget.value = '';
        const failure = next.length > 4 ? '첨부는 최대 4개까지 선택해 주세요.' : next.map(validateMediaFile).find(Boolean);
        if (failure) { setUploadError(failure); return; } setUploadError(''); setFiles(next);
      }} /></label>
      {files.length ? <div className="whisper-files">{files.map((file, i) => <span key={i}>{file.name}</span>)}<button disabled={uploading || !!operation.current} onClick={() => setFiles([])}>선택 지우기</button></div> : null}
      {uploading ? <p role="status">첨부·전송 결과 확인 중 {Math.round(progress * 100)}%</p> : null}
      <form onSubmit={send}><label className="sr-only" htmlFor="whisper-draft">채팅 메시지</label><textarea id="whisper-draft" value={draft} maxLength={4000} disabled={!!operation.current || uploading} onChange={e => setDraft(e.target.value)} rows={2} /><button disabled={busy || uploading || (!draft.trim() && !files.length) || snapshot?.status !== 'active'}>{operation.current ? '전송 결과 확인' : '전송'}</button></form>
      <details><summary>증거 제출</summary><label>증거 내용<input value={clue} disabled={!!clueOperation.current} maxLength={2000} onChange={e => setClue(e.target.value)} /></label><button disabled={busy || !clue.trim() || snapshot?.status !== 'active'} onClick={async () => { clueOperation.current ??= { id: crypto.randomUUID(), body: clue.trim() }; const value = await run('clue', gameId, roomId, clueOperation.current); if (value) { clueOperation.current = null; setClue(''); } else if (rejected.current) clueOperation.current = null; }}>{clueOperation.current ? '증거 제출 결과 확인' : '증거 제출'}</button></details>
    </footer> : null}
  </div>;
}

function WhisperMedia({ file }: { file: Row }) {
  const [url, setUrl] = useState('');
  const alive = useRef(false);
  async function refresh(path: string) {
    if (!alive.current || document.hidden || !supabase) return undefined;
    const result = await supabase.storage.from('community-media').createSignedUrl(path, 60);
    return alive.current && !document.hidden && !result.error ? result.data?.signedUrl : undefined;
  }
  useEffect(() => { alive.current = true; void refresh(text(file.path)).then(value => { if (alive.current) setUrl(value ?? ''); }); return () => { alive.current = false; }; }, [file.path]);
  return <div className="whisper-media">{file.kind === 'video'
    ? <ProtectedVideo src={url} storagePath={text(file.path)} refreshUrl={refresh} controls preload="metadata" aria-label={text(file.fileName)} />
    : <ProtectedImage src={url} storagePath={text(file.path)} refreshUrl={refresh} alt={text(file.fileName)} />}</div>;
}
