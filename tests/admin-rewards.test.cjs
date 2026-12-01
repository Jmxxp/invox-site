const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),vm=require('node:vm');const{randomUUID}=require('node:crypto');
class Element{
 constructor(tag='div'){this.tagName=tag;this.children=[];this.listeners=new Map();this.attributes={};this.value='';this.checked=this.hidden=this.open=false;}
 get valueAsNumber(){return this.value===''?NaN:Number(this.value);}setAttribute(k,v){this.attributes[k]=v;}addEventListener(k,fn){this.listeners.set(k,[...(this.listeners.get(k)||[]),fn]);}
 emit(k,detail){return Promise.all((this.listeners.get(k)||[]).map(fn=>fn({detail,currentTarget:this,preventDefault(){}})));}
 append(...children){this.children.push(...children);}replaceChildren(...children){this.children=children;}reportValidity(){return true;}focus(){this.focused=true;}
 showModal(){this.open=true;}close(){this.open=false;this.emit('close');}all(tag){return this.children.flatMap(child=>[...(child.tagName===tag?[child]:[]),...child.all(tag)]);}reset(){for(const el of this.all('input')){el.value='';el.checked=false;}}
}
const document=new Element('document'),pane=new Element();document.body=new Element('body');document.createElement=tag=>new Element(tag);document.getElementById=id=>id==='commerce-rewards'?pane:null;
const tiers=[['common',30,100,1],['rare',25,250,2],['epic',20,500,3],['mythic',15,1500,4],['legendary',10,5000,5]].map(([rarity,weight,coins,boxes])=>({rarity,weight,coins,boxes}));
const steps=Array.from({length:7},(_,i)=>({index:i+1,coins:50,xp:25,boxes:0,itemId:null}));
let state={revision:1,boxConfig:{enabled:true,price:350,kindWeights:{item:80,coins:18,boxes:2},tiers},calendar:{enabled:true,steps}};
const items=[{id:'skin_a',name:'Conjunto A',slot:'outfits',source:'store',active:true},{id:'skin_b',name:'Ícone B',slot:'profile_icon',source:'event',active:true},{id:'legacy',name:'Peça oculta',slot:'shirt',source:'store',active:true}];
const calls=[];let failConfig=false,resolveHeld=null,held=null;
const window={AdminUI:{lastState:null},AdminCatalog:{find:rows=>[...rows],groupedOptions:(rows,render)=>rows.map(render),async load({page}){page(items);},toInputTime:()=>'',toServerTime:()=>null},InvoxBackend:{async request(action,body,options){assert.equal(options.admin,true);calls.push({action,body:JSON.parse(JSON.stringify(body))});
 if(action==='admin-rewards-state')return state;if(action==='admin-curated-bundles-state')return{offers:[]};
 if(action==='admin-rewards-config-set'){if(failConfig)throw Error('Retry saved configuration');state={revision:2,boxConfig:body.boxConfig,calendar:body.calendar};return state;}
 if(action==='admin-curated-bundle-save')return{offer:{...body,id:'bundle1',updatedAt:'2026-12-01T12:00:00Z',pricingMode:'bundle_discount',kind:'bundle'}};
 if(action==='admin-rewards-player-state'){if(held)await held;return{boxes:2,coins:500,bonusXp:25,level:1,pity:{current:9,remaining:1}};}
 if(action==='admin-rewards-history')return{entries:[],nextCursor:null};
 if(action==='admin-rewards-boxes-adjust')return{boxes:5,coins:500,bonusXp:25,level:1};throw Error('Unexpected action '+action);
}}};
vm.runInNewContext(fs.readFileSync(path.join(__dirname,'../painel-admin/rewards.js'),'utf8'),{window,document,Intl,Date,Array,Map,Set,Object,Boolean,Number,JSON,crypto:{randomUUID}});
const flush=()=>new Promise(resolve=>setImmediate(resolve));const button=(root,label)=>root.all('button').find(el=>el.textContent===label);
const field=(root,label)=>root.all('label').find(el=>el.children[0]?.textContent===label).children[1];
module.exports=(async()=>{
 await document.emit('invox:rewards-open');assert.equal(calls.length,0);
 await document.emit('invox:admin-state');await document.emit('invox:rewards-open');await flush();assert.equal(calls.length,2);
 const config=pane.all('form').find(el=>el.id==='reward-config-form');assert(config);assert.equal(pane.all('h4').filter(el=>el.textContent.startsWith('Presente ')).length,7);assert.equal(field(config,'Preço de uma caixa').value,350);
 assert.equal(field(config,'Prêmio em moedas').min,100);assert.equal(field(config,'Prêmio em moedas').max,5000);
 field(config,'Cosmético (%)').value=81;await config.emit('submit');assert.equal(calls.length,2,'Invalid odds never reach API');
 field(config,'Cosmético (%)').value=80;failConfig=true;await config.emit('submit');const first=calls.at(-1);failConfig=false;await config.emit('submit');assert.equal(calls.at(-1).body.requestId,first.body.requestId);assert.equal(calls.at(-1).body.calendar.steps.length,7);
 await button(pane,'Novo pacote automático').emit('click');const bundle=pane.all('form').find(el=>el!==config);field(bundle,'Nome do pacote').value='Pacote QA';
 const picker=bundle.all('select')[0];assert(!picker.children.some(el=>el.value==='legacy'),'Modular pieces excluded from public bundle selector');
 picker.value='skin_a';await button(bundle,'Adicionar item').emit('click');picker.value='skin_b';await button(bundle,'Adicionar item').emit('click');await bundle.emit('submit');
 assert.equal(calls.at(-1).action,'admin-curated-bundle-save');assert.equal(calls.at(-1).body.discountPercent,30);assert.equal(calls.at(-1).body.itemIds.length,2);assert(!Object.hasOwn(calls.at(-1).body,'price'));
 await flush();assert(pane.all('small').some(el=>el.textContent.includes('30% sobre o valor total')),'The administrator sees the complete bundle price base');
 await document.emit('invox:open-player-rewards',{player:{id:'player1',displayName:'Owner'}});await flush();const dialog=document.body.children[0];assert(dialog.open);assert.match(dialog.children[1].textContent,/2 caixas/);assert.match(dialog.children[1].textContent,/Lendário garantido em 1 abertura/);
 const adjust=dialog.all('form')[0];field(adjust,'Adicionar ou retirar caixas').value=3;field(adjust,'Motivo').value='QA adjustment';await adjust.emit('submit');assert.equal(calls.at(-1).action,'admin-rewards-boxes-adjust');assert.match(dialog.children[1].textContent,/5 caixas/);
 await button(dialog,'Fechar').emit('click');assert.equal(dialog.children[1].textContent,'');assert.equal(field(adjust,'Motivo').value,'');held=new Promise(resolve=>resolveHeld=resolve);const pending=document.emit('invox:open-player-rewards',{player:{id:'player2',displayName:'Other'}});await flush();assert.equal(dialog.children[1].textContent,'','Pending B never displays A balance');await document.emit('invox:admin-clear');resolveHeld();await pending;await flush();assert(!dialog.open);assert.equal(dialog.children[1].textContent,'');assert.equal(dialog.children[0].children[0].textContent,'Caixas do jogador');assert.equal(calls.at(-1).action,'admin-rewards-player-state','Logout blocks late history call');
 console.log('Admin rewards: 7 gifts, exact odds validation, retry UUID, public-category bundles, player adjustment and logout guards.');
})();
