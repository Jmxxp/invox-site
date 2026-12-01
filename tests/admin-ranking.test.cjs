const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm'),path=require('node:path');
const {randomUUID}=require('node:crypto');
class Element{
  constructor(tag='div'){this.tagName=tag;this.value='';this.hidden=false;this.open=false;this.dataset={};this.children=[];this.listeners=new Map();this.isConnected=true;}
  setAttribute(){} addEventListener(k,fn){this.listeners.set(k,[...(this.listeners.get(k)||[]),fn]);}
  emit(k,detail){return Promise.all((this.listeners.get(k)||[]).map(fn=>fn({detail,preventDefault(){}})));}
  dispatchEvent(event){return this.emit(event.type,event.detail);}
  append(...children){this.children.push(...children);} replaceChildren(...children){this.children=children;}
  querySelector(){return this.children[0];}
  querySelectorAll(tag){return this.children.flatMap(child=>[...(child.tagName===tag?[child]:[]),...child.querySelectorAll(tag)]);}
  showModal(){this.open=true;}close(){this.open=false;this.emit('close');}focus(){this.focused=true;}
}
const html=fs.readFileSync(path.join(__dirname,'../painel-admin/index.html'),'utf8');
const elements=new Map([...html.matchAll(/\bid="([^"]+)"/g)].map(row=>[row[1],new Element()]));
const get=id=>elements.get('player-'+id),document=new Element();
document.getElementById=id=>elements.get(id);document.createElement=tag=>new Element(tag);
get('search').append(new Element('button'));elements.get('panel-players').hidden=true;
const player={id:randomUUID(),displayName:'QA <safe>',createdAt:'2026-11-29T12:00:00Z',bannedAt:null,banReason:null,leaderboardExcluded:false};
let failNext=false;const writes=[],toasts=[];
const window={AdminUI:{lastState:{},toast:text=>toasts.push(text)},InvoxBackend:{
  async adminPlayersList(){return {players:[{...player}],nextCursor:null};},
  async adminPlayerRankingSet(body){writes.push(JSON.parse(JSON.stringify(body)));if(failNext){failNext=false;throw Error('Try again');}player.leaderboardExcluded=body.excluded;return {account:{...player},changed:true,replayed:false};},
  async adminPlayerSetBanned(){throw Error('Ranking must never call the ban action');}
}};
vm.runInNewContext(fs.readFileSync(path.join(__dirname,'../painel-admin/players.js'),'utf8'),{window,document,Intl,Date,Map,Array,CustomEvent:class{constructor(type,{detail}){this.type=type;this.detail=detail;}},crypto:{randomUUID}});
const flush=()=>new Promise(resolve=>setImmediate(resolve));
const rankingButton=new Element('button');
const openRanking=()=>document.emit('invox:open-player-moderation',{player,action:'ranking',trigger:rankingButton});
module.exports=(async()=>{
  elements.get('panel-players').hidden=false;await document.emit('invox:panel-change',{panel:'players'});await flush();
  assert.equal(get('list').querySelectorAll('button')[0].textContent,'Abrir conta');
  await openRanking();assert(get('action-dialog').open);assert.match(get('action-copy').textContent,/saldo, XP e itens/);
  get('reason').value='Conta de QA';failNext=true;await get('action-form').emit('submit');
  assert(get('action-dialog').open);assert.equal(get('action-error').textContent,'Try again');
  await get('action-form').emit('submit');assert(!get('action-dialog').open);
  assert.equal(writes.length,2);assert.equal(writes[0].requestId,writes[1].requestId,'Retries retain the idempotency UUID');
  assert.equal(player.leaderboardExcluded,true);assert.equal(player.bannedAt,null);
  assert(rankingButton.focused,'Focus returns to the ranking action in the account detail');
  await openRanking();assert.match(get('action-title').textContent,/Restaurar/);await get('action-form').emit('submit');
  assert.equal(player.leaderboardExcluded,false);assert.notEqual(writes[2].requestId,writes[1].requestId);
  assert.equal(toasts.length,2);await document.emit('invox:admin-clear');assert.equal(get('list').children.length,0);
  console.log('Admin ranking: reversible confirmed action, retry UUID, focus and logout cleanup passed.');
})();
