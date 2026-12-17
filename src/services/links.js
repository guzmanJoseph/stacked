import { registerPlugin, Capacitor } from '@capacitor/core';
export const native = registerPlugin('StackedSocial');
export const ios = Capacitor.getPlatform() === 'ios';
export const origin = 'https://stacked-poker.vercel.app';
export function route(link) {
  try {
    const url = new URL(link);
    if (url.origin !== origin) return null;
    const hit = url.pathname.match(/^\/(join|invite|player|social)\/([a-zA-Z0-9-]+)\/?$/);
    if (!hit) return null;
    const [, kind, value] = hit;
    if (kind === 'social' ? !['feed', 'friends', 'rankings', 'groups'].includes(value) : kind === 'invite' ? !/^[a-f0-9]{64}$/.test(value) : !/^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}$/.test(value)) return null;
    return {
      kind,
      value
    };
  } catch {
    return null;
  }
}
export async function share(text, url) {
  if (ios) return native.share({
    text,
    url
  });
  if (navigator.share) return navigator.share({
    text,
    url
  });
  await navigator.clipboard.writeText(text + ' ' + url);
  window.alert('Link copied');
}
