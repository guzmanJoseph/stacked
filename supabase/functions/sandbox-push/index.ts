// Single-recipient sandbox smoke test only. No delivery is enabled by default.
import {createClient} from "npm:@supabase/supabase-js@2";
const env=(key:string)=>Deno.env.get(key);
const encode=(value:Uint8Array)=>btoa(String.fromCharCode(...value)).replace(/=/g,"").replace(/\+/g,"-").replace(/\//g,"_");
const bytes=(s:string)=>new TextEncoder().encode(s);
const json=(x:unknown)=>encode(bytes(JSON.stringify(x)));

Deno.serve(async request=>{
 const secret=env("STACKED_PUSH_WEBHOOK");
 const recipient=env("STACKED_TEST_USER");
 if(request.method!=="POST" || !secret || !recipient || env("STACKED_SANDBOX_PUSH")!=="enabled" ||
    request.headers.get("x-stacked-secret")!==secret)return new Response(null,{status:403});
 try{
  const {notice}=await request.json();
  const pem=env("APNS_KEY")!.replace(/-----[^-]+-----|\s/g,"");
  const key=await crypto.subtle.importKey("pkcs8",Uint8Array.from(atob(pem),c=>c.charCodeAt(0)),
   {name:"ECDSA",namedCurve:"P-256"},false,["sign"]);
  const header=json({alg:"ES256",kid:env("APNS_KEY_ID")});
  const claims=json({iss:env("APNS_TEAM_ID"),iat:Math.floor(Date.now()/1000)});
  const unsigned=header+"."+claims;
  const sig=await crypto.subtle.sign({name:"ECDSA",hash:"SHA-256"},key,bytes(unsigned));
  const bearer=unsigned+"."+encode(new Uint8Array(sig));
  const db=createClient(env("SUPABASE_URL")!,env("SUPABASE_SERVICE_ROLE_KEY")!);
  const {data,error}=await db.rpc("stacked_claim_push",{recipient,notice_id:notice});
  if(error)throw error;
  let accepted=0;
  for(const {device} of data){
   const response=await fetch("https://api.sandbox.push.apple.com/3/device/"+device,{
    method:"POST",headers:{authorization:"bearer "+bearer,"apns-topic":"stacked.io","apns-push-type":"alert","apns-collapse-id":notice},
    body:JSON.stringify({aps:{alert:{title:"Stacked",body:"You have new activity."}}})
   });
   if(response.ok)accepted++;
   await response.body?.cancel();
  }
  return Response.json({claimed:data.length,accepted});
 }catch{return new Response("Sandbox provider error",{status:502})}
});
