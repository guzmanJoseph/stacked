import { supabase } from '../supabaseClient';

export const AVATAR_BUCKET = 'stacked-avatars';
const types = { 'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp' };
export const MAX_AVATAR_BYTES = 5 * 1024 * 1024;

export function validateAvatar(file) {
  if (!file || !types[file.type]) throw new Error('Choose a JPG, PNG or WebP image.');
  if (!file.size || file.size > MAX_AVATAR_BYTES) throw new Error('Choose an image smaller than 5 MB.');
}

export async function uploadAvatar(userId, file) {
  validateAvatar(file);
  const nonce = Array.from(crypto.getRandomValues(new Uint8Array(16)), v => v.toString(16).padStart(2, '0')).join('');
  const path = userId + '/' + nonce + '.' + types[file.type];
  const bucket = supabase.storage.from(AVATAR_BUCKET);
  const { error } = await bucket.upload(path, file, { contentType: file.type, cacheControl: '3600', upsert: false });
  if (error) throw new Error('Photo upload failed: ' + error.message);
  return bucket.getPublicUrl(path).data.publicUrl;
}

export async function removeAvatar(userId, url) {
  const bucket = supabase.storage.from(AVATAR_BUCKET);
  const prefix = bucket.getPublicUrl(userId + '/').data.publicUrl;
  if (!url.startsWith(prefix)) return;
  const filename = url.slice(prefix.length);
  if (!/^[a-f0-9]{32}\.(jpg|png|webp)$/.test(filename)) return;
  const { error } = await bucket.remove([userId + '/' + filename]);
  if (error) throw error;
}
