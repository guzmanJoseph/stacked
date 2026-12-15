import { supabase } from '../supabaseClient';

export const MEDIA_BUCKET = 'stacked-post-media';
export const MAX_POST_PHOTOS = 5;
export const MAX_POST_BYTES = 10 * 1024 * 1024;
const extensions = { 'image/jpeg':'jpg', 'image/png':'png', 'image/webp':'webp' };

export function validatePostPhoto(file) {
  if (!file || !extensions[file.type]) throw new Error('Choose JPG, PNG or WebP photos.');
  if (!file.size || file.size > MAX_POST_BYTES) throw new Error('Each photo must be under 10 MB.');
}
export async function uploadPostPhoto(userId,file) {
  validatePostPhoto(file);
  const nonce = Array.from(crypto.getRandomValues(new Uint8Array(16)), x => x.toString(16).padStart(2,'0')).join('');
  const path = userId + '/' + nonce + '.' + extensions[file.type];
  const { error } = await supabase.storage.from(MEDIA_BUCKET).upload(path,file,{ contentType:file.type,upsert:false,cacheControl:'60' });
  if (error) throw new Error(error.message);
  return path;
}
export async function signedPostPhotos(paths) {
  if (!paths?.length) return [];
  const { data,error } = await supabase.storage.from(MEDIA_BUCKET).createSignedUrls(paths,120);
  if (error) throw new Error(error.message);
  return paths.map(path => ({ path,url:data?.find(x=>x.path===path)?.signedUrl || '' }));
}
export async function deletePostPhotos(userId,paths) {
  const own = paths.filter(path => path.startsWith(userId + '/') && /^[a-f0-9]{32}\.(jpg|png|webp)$/.test(path.slice(userId.length+1)));
  if (!own.length) return;
  const {error} = await supabase.storage.from(MEDIA_BUCKET).remove(own);
  if (error) throw new Error(error.message);
}
export async function saveSocialPost(args) {
  const {data,error} = await supabase.rpc('stacked_save_post',{args});
  if (error) throw new Error(error.message);
  return data;
}
