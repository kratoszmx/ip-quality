import { chromium } from 'playwright-core';
import { withDedicatedChrome } from '@myutils/web-text/dedicated-chrome';
import { sharedChromeRuntime } from '@myutils/web-text/shared-chrome';

// Every account login of these MCPs lives in the shared Chrome profile (the text
// browser's saved profile); pages are tabs of its one dedicated Chrome. `page`:
// 'own' reads in a hidden tab of its own, 'retain' keeps the hidden tab for the
// next call, 'current' continues on that kept tab. `visible` opens a window of
// the same Chrome for the owner instead of a hidden tab.
export function withSharedChromeTab({ visible = false, page = 'own' }, operation) {
  return withDedicatedChrome(sharedChromeRuntime({ chromium }),
    { locale: 'en-US', window: visible ? 'shown' : 'hidden', deadline: Date.now() + 60_000, page },
    (_session, tab) => operation(tab));
}
