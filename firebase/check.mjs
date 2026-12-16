import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';

// Emulators are the default. --live uses two temporary anonymous test IDs.
const live = process.argv.includes('--live');
const project = live ? 'bluetooth-chat-6942d' : 'demo-nearchat';
const auth = (live ? 'https://identitytoolkit.googleapis.com' : 'http://127.0.0.1:9099/identitytoolkit.googleapis.com') + '/v1/accounts:';
const key = live ? readFileSync(new URL('../lib/firebase_options.dart', import.meta.url),'utf8').match(/apiKey:\s*'([^']+)'/)[1] : 'demo';
const db = (live ? 'https://firestore.googleapis.com' : 'http://127.0.0.1:8080') + '/v1/projects/'+project+'/databases/(default)/documents/';
const accounts = [];
async function request(url, token, method, data) {
  return fetch(url, {method, headers:{'Content-Type':'application/json',...(token ? {Authorization:'Bearer '+token} : {})},body:data && JSON.stringify(data),signal:AbortSignal.timeout(18000)});
}
async function createGuest(){
  const response = await request(auth+'signUp?key='+key,null,'POST',{returnSecureToken:true});
  if (!response.ok) throw Error('Auth '+response.status+' '+(await response.json()).error?.message);
  const guest = await response.json();
  accounts.push(guest);
  return guest;
}
let record;
let created = false;
try {
  const first = await createGuest();
  const second = await createGuest();
  const filename = {stringValue:'history-v1.json'};
  record = db+'localPaths/'+first.localId;
  const save = (token,fields)=>request(record,token,'PATCH',{fields});
  const result = await save(first.idToken, {path:filename});
  if(!result.ok) throw Error('Path write '+result.status+' '+(await result.json()).error?.message);
  created = true;
  const result2 = await request(record,first.idToken,'GET');
  assert.equal(result2.status,200);
  assert.deepEqual((await result2.json()).fields,{path:filename});
  for (const token of [second.idToken,null]) {
    assert.equal((await request(record,token,'GET')).status,403);
    assert.equal((await save(token,{path:filename})).status,403);
    assert.equal((await request(record,token,'DELETE')).status,403);
  }
  if(!live){
    assert.equal((await save(first.idToken,{path:filename,payload:{stringValue:'rejected'}})).status,403);
    assert.equal((await save(first.idToken,{path:{stringValue:'other.json'}})).status,403);
    assert.equal((await request(db+'users/'+first.localId+'/backups/latest',first.idToken,'PATCH',{fields:{path:filename}})).status,403);
    assert.equal((await request(db+'localPaths',first.idToken,'GET')).status,403);
  }
  console.log('PASS '+project+' anonymous registration, exact path, owner access and isolation.');
} finally {
  if (created) assert.equal((await request(record,accounts[0].idToken,'DELETE')).status,200);
  for (const user of accounts) {
    const result = await request(auth+'delete?key='+key,null,'POST',{idToken:user.idToken});
    assert.equal(result.status,200);
  }
  console.log('Removed test documents and '+accounts.length+' temporary identities.');
}
