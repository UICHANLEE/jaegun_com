import { render } from '@testing-library/react';
import { afterEach, expect, it, vi } from 'vitest';
import { useMobileViewport } from '../components/useMobileViewport';

let resize: () => void;
let height = 68;
const disconnect = vi.fn();
class Observer {
  constructor(callback: () => void) { resize = callback; }
  observe() {}
  disconnect = disconnect;
}
function Shell({ path = '/app/home', menu = true }) {
  useMobileViewport(path);
  return menu ? <nav className="bottom-nav" /> : null;
}
afterEach(() => { vi.restoreAllMocks(); vi.unstubAllGlobals(); height = 68; disconnect.mockClear(); });
function setup() {
  vi.stubGlobal('ResizeObserver', Observer);
  vi.spyOn(HTMLElement.prototype, 'getBoundingClientRect').mockImplementation(() => ({ height } as DOMRect));
}
it('tracks actual menu growth instead of assuming a device height', () => {
  setup();
  const result = render(<Shell />);
  expect(document.documentElement.style.getPropertyValue('--mobile-navigation-height')).toBe('68px');
  height = 104.5; resize();
  expect(document.documentElement.style.getPropertyValue('--mobile-navigation-height')).toBe('105px');
  result.unmount();
  expect(disconnect).toHaveBeenCalled();
  expect(document.documentElement.style.getPropertyValue('--mobile-navigation-height')).toBe('');
});
it('clears old menu geometry for detail routes and measures again on return', () => {
  setup();
  const result = render(<Shell />);
  result.rerender(<Shell path="/app/chats/one" menu={false} />);
  expect(document.documentElement.style.getPropertyValue('--mobile-navigation-height')).toBe('');
  height = 90;
  result.rerender(<Shell path="/app/home" />);
  expect(document.documentElement.style.getPropertyValue('--mobile-navigation-height')).toBe('90px');
});
