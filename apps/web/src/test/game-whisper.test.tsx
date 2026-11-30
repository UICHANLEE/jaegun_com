import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import { beforeEach, expect, it, vi } from 'vitest';
import { GameWhisperLobbyPage, GameWhisperRoomPage } from '../pages/GameWhisperPages';
const mock = vi.hoisted(() => ({ rpc: vi.fn(), viewer: { profile: { id: 'actor-a', globalRole: 'user' }, membership: { id: 'member-a', status: 'active' } }, mode: 'supabase', consentGateOpen: true, organizations: [] }));
vi.mock('../data/AppDataProvider', () => ({ useAppData: () => mock }));
const media = vi.hoisted(() => ({upload:vi.fn(),sign:vi.fn()}));
vi.mock('../data/supabase', () => ({ supabase: { rpc: mock.rpc, storage:{from:()=>({createSignedUrl:media.sign})} } }));
vi.mock('../data/mediaUpload',async importActual => ({...await importActual<typeof import('../data/mediaUpload')>(),uploadCommunityFile:media.upload}));
const game = { id: 'game-a', title: '크라임씬', ppt_version: 'PPT v1', notice: '진행자 열람 및 삭제 자료 30일 보존', status: 'active', joined: false };
beforeEach(() => { vi.clearAllMocks(); mock.mode = 'supabase'; mock.viewer.profile.id = 'actor-a'; mock.consentGateOpen = true; mock.rpc.mockResolvedValue({ data: { games: [game] }, error: null }); });
it('does not enter automatically and records the exact explanation only after a user check', async () => {
 render(<MemoryRouter><GameWhisperLobbyPage /></MemoryRouter>);
 const button = await screen.findByRole('button', { name: '설명 확인 후 참여' });
 expect(screen.getByRole('heading', { name: '채팅' })).toBeVisible();
 expect(screen.queryByText(/밀담/)).not.toBeInTheDocument();
 expect(button).toBeDisabled(); expect(mock.rpc).toHaveBeenCalledTimes(1);
 fireEvent.click(screen.getByRole('checkbox'));
 fireEvent.click(button);
 await waitFor(() => expect(mock.rpc).toHaveBeenCalledWith('game_whisper', expect.objectContaining({ p_action: 'join', p_expected_actor_id: 'actor-a', p_payload: { accepted: true, ppt_version: game.ppt_version, notice: game.notice } })));
});
it('does not expose working game data in demo mode', () => {
 mock.mode = 'demo'; render(<MemoryRouter><GameWhisperLobbyPage /></MemoryRouter>);
 expect(screen.getByRole('status')).toHaveTextContent('데모에서는'); expect(mock.rpc).not.toHaveBeenCalled();
});
it('sends an image-only message with its actual owned attachment payload', async () => {
 mock.rpc.mockResolvedValue({data:{organization_id:'church-a',status:'active',players:[],messages:[]},error:null});
 media.upload.mockImplementation(async (_file,request) => ({path:`church-a/whispers/room-a/${request.objectId}.png`,kind:'image',mimeType:'image/png',byteSize:8}));
 render(<MemoryRouter initialEntries={['/app/chats/whispers/game-a/room-a']}><Routes><Route path='/app/chats/whispers/:gameId/:roomId' element={<GameWhisperRoomPage />} /></Routes></MemoryRouter>);
 await screen.findByText('아직 메시지가 없습니다.');
 const file=new File([new Uint8Array([137,80,78,71,13,10,26,10])],'사진.png',{type:'image/png'});
 fireEvent.change(screen.getByLabelText('사진·영상 첨부'),{target:{files:[file]}});
 fireEvent.click(screen.getByRole('button',{name:'전송'}));
 await waitFor(()=>expect(mock.rpc).toHaveBeenCalledWith('game_whisper',expect.objectContaining({p_action:'send',p_payload:expect.objectContaining({body:'',attachments:[expect.objectContaining({fileName:'사진.png',kind:'image',byteSize:8})]})})));
 expect(media.upload).toHaveBeenCalledWith(file,expect.objectContaining({purpose:'whisper',organizationId:'church-a',targetId:'room-a'}),expect.any(Function));
});
it('does not turn PDF files into a chat attachment', async () => {
 mock.rpc.mockResolvedValue({data:{organization_id:'church-a',status:'active',players:[],messages:[]},error:null});
 render(<MemoryRouter initialEntries={['/app/chats/whispers/game-a/room-a']}><Routes><Route path='/app/chats/whispers/:gameId/:roomId' element={<GameWhisperRoomPage />} /></Routes></MemoryRouter>);
 await screen.findByText('아직 메시지가 없습니다.');
 media.upload.mockClear();
 fireEvent.change(screen.getByLabelText('사진·영상 첨부'),{target:{files:[new File(['%PDF'],'문서.pdf',{type:'application/pdf'})]}});
 expect(screen.getByRole('alert')).toHaveTextContent('사진 또는');
 expect(media.upload).not.toHaveBeenCalled();
 expect(screen.getByRole('button',{name:'전송'})).toBeDisabled();
});
it('does not duplicate an upload and never sends after leaving its actor-bound screen', async () => {
 mock.rpc.mockResolvedValue({data:{organization_id:'church-a',status:'active',players:[],messages:[]},error:null});
 let finish!: (value:unknown)=>void;
 media.upload.mockImplementation(()=>new Promise(resolve=>{finish=resolve;}));
 const view=render(<MemoryRouter initialEntries={['/app/chats/whispers/game-a/room-a']}><Routes><Route path='/app/chats/whispers/:gameId/:roomId' element={<GameWhisperRoomPage />} /></Routes></MemoryRouter>);
 await screen.findByText('아직 메시지가 없습니다.');
 media.upload.mockClear();
 fireEvent.change(screen.getByLabelText('사진·영상 첨부'),{target:{files:[new File([new Uint8Array([137,80,78,71,13,10,26,10])],'사진.png',{type:'image/png'})]}});
 const send=screen.getByRole('button',{name:'전송'}); fireEvent.click(send); fireEvent.click(send);
 expect(media.upload).toHaveBeenCalledTimes(1);
 view.unmount(); finish({path:'path.png',kind:'image',mimeType:'image/png',byteSize:8});
 await Promise.resolve(); await Promise.resolve();
 expect(mock.rpc.mock.calls.filter(([,args])=>args.p_action==='send')).toHaveLength(0);
});
it('does not duplicate a pending join', async () => {
 mock.rpc.mockImplementation((_name, args) => args.p_action === 'join' ? new Promise(() => {}) : Promise.resolve({data:{games:[game]},error:null}));
 render(<MemoryRouter><GameWhisperLobbyPage /></MemoryRouter>);
 const button = await screen.findByRole('button', { name: '설명 확인 후 참여' }); fireEvent.click(screen.getByRole('checkbox'));
 fireEvent.click(button); fireEvent.click(button);
 expect(mock.rpc.mock.calls.filter(([,args]) => args.p_action === 'join')).toHaveLength(1);
});
it('shows a connection failure without manufacturing a conversation', async () => {
 mock.rpc.mockResolvedValue({data:null,error:{message:'PGRST202 schema cache'}});
 render(<MemoryRouter><GameWhisperLobbyPage /></MemoryRouter>);
 expect(await screen.findByRole('alert')).toHaveTextContent('서버 연결');
 expect(screen.queryByRole('button',{name:'설명 확인 후 참여'})).not.toBeInTheDocument();
});
it('keeps explanation text outside the actual conversation and masks deleted bodies', async () => {
 mock.rpc.mockResolvedValue({data:{status:'active',players:[],messages:[{id:'msg',seq:1,sender_id:'other',deleted:true,body:null,created_at:'2026-10-19T01:00:00Z'}]},error:null});
 render(<MemoryRouter initialEntries={['/app/chats/whispers/game-a/room-a']}><Routes><Route path='/app/chats/whispers/:gameId/:roomId' element={<GameWhisperRoomPage />} /></Routes></MemoryRouter>);
 expect(await screen.findByText('삭제된 메시지입니다.')).toBeVisible();
 expect(screen.getByRole('heading', { name: '채팅' })).toBeVisible();
 expect(screen.getByRole('textbox', { name: '채팅 메시지' })).toBeVisible();
 expect(screen.queryByText(/밀담/)).not.toBeInTheDocument();
 expect(screen.queryByText(game.notice)).not.toBeInTheDocument();
 expect(screen.queryByText(/진행자는/)).not.toBeInTheDocument();
});
