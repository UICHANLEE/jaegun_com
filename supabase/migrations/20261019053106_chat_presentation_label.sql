begin;
-- Presentation-only default for newly created chats. Existing explanations and
-- participant acknowledgements remain immutable; no row updates or grant changes.
alter table private.whisper_games alter column notice set default
 '진행자는 채팅과 증거 제출 내역을 확인할 수 있습니다. 삭제 메시지는 삭제 후 최대 30일 보관 후 자동 정리됩니다.';
commit;
