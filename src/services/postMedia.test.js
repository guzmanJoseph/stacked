import { validatePostPhoto,MAX_POST_BYTES } from './postMedia';
jest.mock('../supabaseClient',()=>({supabase:{}}));
test('accepts supported photos',()=>expect(()=>validatePostPhoto({type:'image/jpeg',size:100})).not.toThrow());
test('rejects other formats and empty or oversized files',()=>{
 for(const f of [{type:'image/svg+xml',size:100},{type:'image/png',size:0},{type:'image/webp',size:MAX_POST_BYTES+1}]) expect(()=>validatePostPhoto(f)).toThrow();
});
