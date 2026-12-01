const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),vm=require('node:vm');
class Element{
 constructor(tag='div'){this.tagName=tag;this.children=[];this.listeners=new Map();this.attributes={};this.value='';this.checked=this.hidden=this.disabled=false;this.dataset={};this.textContent='';}
 setAttribute(k,v){this.attributes[k]=v;}addEventListener(k,fn){this.listeners.set(k,[...(this.listeners.get(k)||[]),fn]);}
 emit(k,detail){return Promise.all((this.listeners.get(k)||[]).map(fn=>fn({detail,currentTarget:this,preventDefault(){}})));}
 append(...children){this.children.push(...children);}replaceChildren(...children){this.children=children;}reportValidity(){return true;}focus(){}
 querySelector(){return null;}all(tag){return this.children.flatMap(child=>[...(child.tagName===tag?[child]:[]),...child.all(tag)]);}
 reset(){for(const el of this.all('input')){el.value='';el.checked=false;}}
}
const document=new Element('document'),pane=new Element();document.createElement=tag=>new Element(tag);document.getElementById=id=>id==='commerce-rewards'?pane:null;
const goals=[50,100,300,1000].map((target,i)=>({id:'goal_'+i,target,itemId:'item_'+i}));let state={status:'active',revision:1,enabled:false,providerVerified:false,policyReference:'',reviewedAt:null,goals};
const calls=[];let failure=null,held=null,resolveHeld=null;
const window={AdminUI:{lastState:null},AdminCatalog:{async load({page}){page(goals.map(goal=>({id:goal.itemId,name:'Prêmio '+goal.target})));}},InvoxBackend:{async request(action,body,options){assert.equal(options.admin,true);calls.push({action,body:JSON.parse(JSON.stringify(body))});if(held)await held;if(failure)throw failure;
 if(action==='admin-live-rewards-state')return structuredClone(state);
 if(action==='admin-live-rewards-config-set'){assert.deepEqual(Object.keys(body).sort(),['enabled','expectedRevision','policyReference','providerVerified']);state={...state,...body,revision:state.revision+1,reviewedAt:'2026-12-01T15:00:00Z'};delete state.expectedRevision;return structuredClone(state);}
 if(action==='admin-live-channel-bind'){assert.deepEqual(Object.keys(body).sort(),['channel','confirmOwnership','playerId']);return{status:'active',playerId:body.playerId,channel:body.channel};}throw Error(action);
}}};
vm.runInNewContext(fs.readFileSync(path.join(__dirname,'../painel-admin/creator-live.js'),'utf8'),{window,document,Intl,Date,Array,Map,Object,Boolean,Number,JSON,Error});
const flush=()=>new Promise(resolve=>setImmediate(resolve));
const section=()=>pane.children.find(el=>el.id==='creator-live-programme');
const form=id=>section().all('form').find(el=>el.id===id);
const field=(root,label)=>root.all('label').find(el=>el.children[0]?.textContent===label).children[1];
const toggle=(root,label)=>root.all('label').find(el=>el.children[1]?.textContent===label).children[0];
const strings=root=>[root.textContent,...root.children.flatMap(strings)].join(' ');
const auth=async name=>{window.AdminUI.lastState={admin:{username:name}};await document.emit('invox:admin-state',window.AdminUI.lastState);};
module.exports=(async()=>{
 await document.emit('invox:rewards-open');assert.equal(calls.length,0);assert(form('creator-live-config').children[0].disabled);
 await auth('owner');assert.equal(calls.length,0,'No background request before opening');
 await document.emit('invox:rewards-open');await flush();assert.equal(calls.length,1);assert.equal(section().all('article').length,4);assert.match(strings(section()),/1.000 moedas em uma LIVE/);assert.match(strings(section()),/Prêmio 300/);assert.match(strings(section()),/Desativado/);
 const config=form('creator-live-config'),bind=form('creator-live-binding');
 toggle(config,'Disponibilizar recompensas Creator LIVE').checked=true;await config.emit('submit');assert.equal(calls.length,1,'Unreviewed enable never submitted');
 toggle(config,'Confirmei a autorização do provedor e as políticas aplicáveis').checked=true;field(config,'Referência da autorização ou política revisada').value='https://provider.example/authorization';
 failure=Object.assign(Error('Not configured'),{code:'integration_not_configured'});await config.emit('submit');await flush();assert.match(strings(config),/programa não foi ativado/);assert.match(strings(section()),/Desativado/,'Badge never changes before server confirmation');
 failure=null;await config.emit('submit');await flush();assert.equal(state.enabled,true);assert.match(strings(section()),/Ativo/);assert.equal(calls.at(-1).body.expectedRevision,1);
 const beforeBind=calls.length;field(bind,'ID interno do jogador (UUID)').value='invalid';field(bind,'Canal da LIVE').value='https://bad';await bind.emit('submit');assert.equal(calls.length,beforeBind);
 field(bind,'ID interno do jogador (UUID)').value='00000000-0000-4000-8000-000000000001';field(bind,'Canal da LIVE').value='@Creator.Test';await bind.emit('submit');assert.equal(calls.length,beforeBind,'Ownership confirmation required');
 toggle(bind,'Verifiquei que este jogador é o titular do canal informado').checked=true;await bind.emit('submit');await flush();assert.equal(calls.at(-1).body.channel,'creator.test');assert.equal(calls.at(-1).body.confirmOwnership,true);assert.match(strings(bind),/Canal @creator.test vinculado/);
 held=new Promise(resolve=>resolveHeld=resolve);const beforeWrite=calls.length;await config.emit('submit');await config.emit('submit');assert.equal(calls.length,beforeWrite+1,'Double click does not repeat mutation');
 await document.emit('invox:admin-clear');resolveHeld();held=null;await flush();assert.equal(section().all('article').length,0);assert(!strings(config).includes('confirmada'));assert(form('creator-live-config').children[0].disabled,'Logout disables writes');
 await auth('other');await document.emit('invox:rewards-open');await flush();assert.equal(section().all('article').length,4);
 held=new Promise(resolve=>resolveHeld=resolve);const refresh=section().all('button').find(el=>strings(el).includes('Atualizar Creator LIVE'));const refreshing=refresh.emit('click');await flush();await document.emit('invox:admin-clear');resolveHeld();held=null;await refreshing;await flush();assert.equal(section().all('article').length,0,'Late response after logout cannot repopulate account');
 await auth('third');await document.emit('invox:rewards-open');await flush();failure=Object.assign(Error('No permission'),{code:'forbidden'});await form('creator-live-config').emit('submit');await flush();assert.match(strings(form('creator-live-config')),/administrativa autorizada/);failure=null;
 console.log('Creator LIVE admin: authenticated lazy load, four canonical goals, review/secret guard, exact mutations, channel ownership, dedup writes, logout and account isolation passed.');
})();
