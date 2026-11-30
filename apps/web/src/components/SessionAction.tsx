import { useRef, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { useAppData } from '../data/AppDataProvider';

/** Entry points only: session invalidation stays in the shared auth provider. */
export function SessionAction() {
  const { viewer, signOut } = useAppData();
  const navigate = useNavigate();
  const pendingRef = useRef(false);
  const [pending, setPending] = useState(false);
  const [error, setError] = useState('');
  if (!viewer) return <Link className="button button--secondary" to="/auth">로그인</Link>;
  async function logout() {
    if (pendingRef.current) return;
    pendingRef.current = true;
    setPending(true);
    setError('');
    try {
      await signOut();
      navigate('/auth', { replace: true });
    } catch {
      setError('로그아웃을 완료하지 못했습니다. 다시 시도해 주세요.');
    } finally {
      pendingRef.current = false;
      setPending(false);
    }
  }
  return <div>
    <button type="button" className="button button--secondary" disabled={pending} aria-busy={pending} onClick={() => void logout()}>{pending ? '로그아웃 중…' : '로그아웃'}</button>
    {error ? <p role="alert">{error}</p> : null}
  </div>;
}
