import React,{useState,useEffect,useRef} from 'react';
import { fmt } from '../utils/calc';
import { MAX_POST_PHOTOS,validatePostPhoto,uploadPostPhoto,signedPostPhotos,deletePostPhotos,saveSocialPost } from '../services/postMedia';

export const DETAIL_FIELDS = [
 ['location','Location','Casino or home game'],
 ['game','Game','No-limit Hold’em, PLO…'],
 ['stakes','Stakes','$1/$2, $2/$5…'],
 ['format','Format','Cash game, tournament…'],
 ['highlight','Session highlight','A memorable hand or moment'],
 ['mood','How it went','A short reflection']
];

export function usePostPhotos(paths) {
 const key=JSON.stringify(paths || []);
 const [loaded,setLoaded]=useState({key:'',photos:[],error:''});
 useEffect(()=>{
  let active=true;
  const list=JSON.parse(key);
  async function load(){
   try { const photos=await signedPostPhotos(list); if(active)setLoaded({key,photos,error:''}); }
   catch(e){if(active)setLoaded({key,photos:[],error:e.message});}
  }
  load();
  const timer=list.length ? setInterval(load,90000) : null;
  return ()=>{active=false;if(timer)clearInterval(timer);};
 },[key]);
 return loaded.key===key ? loaded : {photos:[],error:''};
}

export function PostGallery({paths}) {
 const {photos,error}=usePostPhotos(paths);
 const [index,setIndex]=useState(0);
 const rail=useRef(null);
 useEffect(()=>{setIndex(0);if(rail.current)rail.current.scrollLeft=0;},[paths]);
 if(!paths?.length)return null;
 const move=i=>{const el=rail.current;if(el){el.scrollTo({left:el.clientWidth*i,behavior:'smooth'});setIndex(i);}};
 return <div className="rich-gallery">
  <div className="rich-gallery-track" ref={rail} onScroll={e=>{const el=e.currentTarget;setIndex(Math.round(el.scrollLeft/Math.max(el.clientWidth,1)));}}>
   {paths.map((path,i)=>{const photo=photos.find(p=>p.path===path);return <div className="rich-gallery-slide" key={path}>{photo?.url?<img src={photo.url} alt={'Post photo '+(i+1)} loading="lazy" referrerPolicy="no-referrer"/>:<span className="social-muted">{error?'Photo unavailable':'Loading photo…'}</span>}</div>;})}
  </div>
  {paths.length>1&&<><span className="rich-gallery-count">{Math.min(index+1,paths.length)}/{paths.length}</span><div className="rich-gallery-dots">{paths.map((p,i)=><button key={p} type="button" className={i===index?'active':''} onClick={()=>move(i)} aria-label={'Show photo '+(i+1)}/>)}</div></>}
 </div>;
}

function LocalPhoto({file}) {
 const [url,setUrl]=useState('');
 useEffect(()=>{const next=URL.createObjectURL(file);setUrl(next);return()=>URL.revokeObjectURL(next);},[file]);
 return url?<img src={url} alt="Selected attachment"/>:null;
}

export default function PostComposer({post,user,sessions,done,cancel}) {
 const [caption,setCaption]=useState(post?.caption||'');
 const [session,setSession]=useState(post?.session_id || '');
 const [type,setType]=useState(post?.session_type||'Poker session');
 const [profit,setProfit]=useState(post?.share_profit ?? false);
 const [details,setDetails]=useState(post?.details||{});
 const [photos,setPhotos]=useState((post?.media_paths||[]).map(path=>({path})));
 const [busy,setBusy]=useState(false);
 const [error,setError]=useState('');
 const picker=useRef(null);
 const inFlight=useRef(false);
 const oldPaths=post?.media_paths||[];
 const {photos:signed}=usePostPhotos(oldPaths);
 const selected=sessions.find(s=>String(s.id)===String(session));
 const hasContent=caption.trim()||session||photos.length||Object.values(details).some(v=>String(v).trim());
 const choose=e=>{
  const files=Array.from(e.target.files||[]);e.target.value='';
  if(!files.length)return;
  try{
   if(photos.length+files.length>MAX_POST_PHOTOS)throw new Error('Choose up to five photos per post.');
   files.forEach(validatePostPhoto);
   setPhotos(prev=>[...prev,...files.map(file=>({file}))]);setError('');
  }catch(err){setError(err.message);}
 };
 const submit=async e=>{
  e.preventDefault();if(inFlight.current||!hasContent)return;
  inFlight.current=true;setBusy(true);setError('');
  
  try{
   const media_paths=[];
   for(const photo of photos){
    if(photo.path)media_paths.push(photo.path);
    else{const path=await uploadPostPhoto(user.id,photo.file);media_paths.push(path);}
   }
   const extra=Object.fromEntries(Object.entries(details).map(([k,v])=>[k,String(v).trim()]).filter(([,v])=>v));
   await saveSocialPost({post_id:post?.id||null,session_id:session||null,session_type:type,caption,share_profit:!!session&&profit,media_paths,details:extra});
   const removed=oldPaths.filter(p=>!media_paths.includes(p));
   if(removed.length)try{await deletePostPhotos(user.id,removed);}catch(e){console.warn('Removed photo cleanup failed',e);}
   done(post?'Post updated.':'Post shared.');
  }catch(e){
   // A transport failure may follow a successful write. Do not delete uploads
   // blindly; unreferenced objects remain private to their owner.
   setError(e.message);
  }finally{inFlight.current=false;setBusy(false);}
 };
 return <form className="rich-composer social-form" onSubmit={submit}>
  <div className="rich-composer-intro"><span className="social-muted">{post?'Update your post without losing likes or comments.':'Share a moment with your poker community.'}</span><span className="social-muted">{caption.length}/1000</span></div>
  <textarea aria-label="Caption" className="form-input rich-caption-input" placeholder="What’s on your mind?" maxLength={1000} value={caption} onChange={e=>setCaption(e.target.value)} disabled={busy}/>
  <section className="rich-photo-section">
   <div className="social-row"><h2 className="social-grow">Photos</h2><small>{photos.length}/5</small></div>
   <input type="file" multiple hidden ref={picker} accept="image/jpeg,image/png,image/webp" onChange={choose}/>
   <div className="rich-photo-grid">
    {photos.map((photo,i)=><div className="rich-photo-tile" key={photo.path||i}>{photo.file?<LocalPhoto file={photo.file}/>:<img src={signed.find(p=>p.path===photo.path)?.url||undefined} alt="Current attachment"/>}<button type="button" disabled={busy} aria-label={'Remove photo '+(i+1)} onClick={()=>setPhotos(v=>v.filter((_,j)=>j!==i))}>×</button></div>)}
    {photos.length<MAX_POST_PHOTOS&&<button className="rich-add-photo" type="button" disabled={busy} onClick={()=>picker.current?.click()}><i className="ti ti-photo-plus" aria-hidden="true"/><span>Add photos</span></button>}
   </div>
   <small>Optional · JPG, PNG, WebP · 10 MB each</small>
  </section>
  <section className="rich-session-section">
   <label>Link a session <small>Optional</small><select className="form-input" value={session} disabled={busy} onChange={e=>{setSession(e.target.value);setProfit(false);}}><option value="">No session — regular post</option>{sessions.map(s=><option key={s.id} value={String(s.id)}>{s.date} · {s.opp||'Poker session'} · {fmt(s.pnl)}</option>)}{session&&!selected&&<option value={session}>Previously linked session</option>}</select></label>
   {session&&<><label>Session title<input className="form-input" maxLength={80} value={type} onChange={e=>setType(e.target.value)} disabled={busy}/></label><label className="social-check"><input type="checkbox" checked={profit} onChange={e=>setProfit(e.target.checked)} disabled={busy}/><span>Include net profit/loss<small>Buy-in, cash-out and private notes are never shared automatically.</small></span></label></>}
  </section>
  <details className="social-privacy rich-details"><summary><i className="ti ti-adjustments" aria-hidden="true"/> More details <span className="social-muted">{Object.values(details).filter(v=>String(v).trim()).length||'Optional'}</span><i className="ti ti-chevron-down" aria-hidden="true"/></summary><div className="rich-details-fields">{DETAIL_FIELDS.map(([key,label,placeholder])=><label key={key}>{label}<input className="form-input" maxLength={key==='highlight'?300:100} value={details[key]||''} placeholder={placeholder} onChange={e=>setDetails(v=>({...v,[key]:e.target.value}))} disabled={busy}/></label>)}</div></details>
  <p className="social-muted rich-privacy-note"><i className="ti ti-lock" aria-hidden="true"/> Your account privacy settings determine who can see this post.</p>
  {error&&<p role="alert" className="social-negative">{error}</p>}
  <button className="social-pill primary social-save" type="submit" disabled={busy||!hasContent}>{busy?'Saving…':post?'Save changes':'Share post'}</button>
  <button className="social-text-button" type="button" disabled={busy} onClick={cancel}>Cancel</button>
 </form>;
}
