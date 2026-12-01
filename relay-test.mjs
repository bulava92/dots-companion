import assert from 'node:assert/strict';
import {makeMailbox,servers} from './relay.mjs';
let millis=1_800_000_000_000;
const device='11111111-1111-4111-8111-111111111111',token='X'.repeat(43);
const auth={authorization:'Bearer '+token,'x-companion-device':device};
const b=makeMailbox({device,token,now:()=>millis});
assert.equal(b.poll({})[0],404);
assert.equal(b.poll({...auth,authorization:'Bearer '+'Y'.repeat(43)})[0],404);
assert.deepEqual(b.poll(auth),[200,{commands:[]}]);
assert.equal(b.publish({kind:'shell'})[0],400);
assert.equal(b.publish({kind:'wink',text:'illegal'})[0],400);
assert.equal(b.publish({kind:'card',text:'x'.repeat(241)})[0],400);
assert.equal(b.publish({kind:'card',text:'Привет'})[0],202);
assert.equal(b.publish({kind:'wink'})[0],202);
assert.equal(b.publish({kind:'confetti'})[0],202);
assert.equal(b.poll(auth)[1].commands.length,3);
assert.equal(b.publish({kind:'wink',url:'https://example.org'})[0],400);
assert.equal(b.publish({kind:'wink'})[0],202);
assert.equal(b.publish({kind:'wink'})[0],429);
millis+=16_000;assert.deepEqual(b.poll(auth),[200,{commands:[]}]);
const {poll,push}=servers(b);for(const s of [poll,push])await new Promise(ok=>s.listen(0,'127.0.0.1',ok));
try{
 const base=s=>'http://127.0.0.1:'+s.address().port;
 assert.equal((await fetch(base(poll)+'/enqueue',{method:'POST'})).status,404);
 const headers={'content-type':'application/json'};
 assert.equal((await fetch(base(push)+'/enqueue',{method:'POST',headers,body:'{"kind":"wink"}'})).status,202);
 const result=await fetch(base(poll)+'/api/companion/v1/poll',{headers:auth});
 assert.equal((await result.json()).commands[0].kind,'wink');
 console.log('17 relay assertions OK');
}finally{await Promise.all([poll,push].map(s=>new Promise(ok=>s.close(ok))));}

