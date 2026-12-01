import {createServer} from 'node:http';
import {randomUUID,createHash,timingSafeEqual} from 'node:crypto';
export const kinds = new Set(['card','wink','confetti']);
const keyPattern=/^[A-Za-z0-9_-]{43}$/;
const devicePattern=/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/;
const digest=s=>createHash('sha256').update(s).digest();
export function makeMailbox({device,token,now=Date.now}){
 if(!devicePattern.test(device)||!keyPattern.test(token))throw Error('invalid enrollment');
 const code=digest('Bearer '+token);
 let queue=[], recent=[];
 const clean=()=>{queue=queue.filter(x=>x.expiresAt*1000>now());recent=recent.filter(t=>t>now()-10_000);};
 return {
   poll(headers){
     const auth=headers.authorization;
     if(headers['x-companion-device']!==device||typeof auth!=='string'||auth.length!==50||!timingSafeEqual(digest(auth),code))return [404,{}];
     clean();return [200,{commands:queue}];
   },
   publish(input){
     if(!input||Object.getPrototypeOf(input)!==Object.prototype||Object.keys(input).some(k=>k!=='kind'&&k!=='text')||!kinds.has(input.kind))return [400,{}];
     const text=input.text;
     if(input.kind==='card'?(typeof text!=='string'||!text.trim()||[...text].length>240||/[\u0000-\u0008\u000b-\u001f\u007f]/.test(text)):text!==undefined)return [400,{}];
     clean();
     if(recent.length>=4)return [429,{}];
     const item={id:randomUUID(),kind:input.kind,expiresAt:Math.floor(now()/1000)+15,...(input.kind==='card'?{text}:{})};
     recent.push(now());queue=[...queue,item].slice(-4);
     return [202,{queued:true,id:item.id,expiresAt:item.expiresAt}];
   }
 };
}
export function servers(mailbox){
 const reply=(res,[status,body])=>{res.writeHead(status,{'content-type':'application/json','cache-control':'no-store','x-content-type-options':'nosniff'});res.end(JSON.stringify(body));};
 const poll=createServer((req,res)=>reply(res,req.url==='/api/companion/v1/poll'&&req.method==='GET'?mailbox.poll(req.headers):[404,{}]));
 const push=createServer(async(req,res)=>{
   if(req.url!=='/enqueue'||req.method!=='POST'||req.headers['content-type']!=='application/json')return reply(res,[404,{}]);
   const size=Number(req.headers['content-length']);if(!Number.isSafeInteger(size)||size<1||size>1200)return reply(res,[413,{}]);
   try{
     let chunks=[],n=0;for await (const b of req){n+=b.length;if(n>1200)return reply(res,[413,{}]);chunks.push(b);}
     if(n!==size)return reply(res,[400,{}]);
     return reply(res,mailbox.publish(JSON.parse(Buffer.concat(chunks).toString('utf8'))));
   }catch{return reply(res,[400,{}]);}
 });
 for(const s of [poll,push]){s.requestTimeout=5000;s.headersTimeout=5000;s.keepAliveTimeout=3000;s.maxHeadersCount=20;}
 return {poll,push};
}

