const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm'),path=require('node:path');
class Element{
 constructor(tag='div'){this.tagName=tag;this.children=[];this.listeners=new Map();this.hidden=false;this.open=false;this.isConnected=true;}
 setAttribute(){} addEventListener(k,fn){this.listeners.set(k,[...(this.listeners.get(k)||[]),fn]);}
 emit(k,detail){return Promise.all((this.listeners.get(k)||[]).map(fn=>fn({detail,preventDefault(){}})));}
 append(...children){this.children.push(...children);}replaceChildren(...children){this.children=children;}
 showModal(){this.open=true;}close(){this.open=false;this.emit('close');}focus(){this.focused=true;}
 all(tag){return this.children.flatMap(c=>[...(c.tagName===tag?[c]:[]),...c.all(tag)]);}
}
const document=new Element('document');document.body=new Element('body');document.createElement=tag=>new Element(tag);
const calls=[];let held=null,resolveHeld=null;
const receipt={id:'receipt1',createdAt:'2026-12-01T01:00:00.123456Z',productName:'<Unsafe> but plain text',coins:1500,itemIds:['item1']};
const window={AdminUI:{lastState:{}},InvoxBackend:{
 async adminPlayerSummary(body){calls.push(['summary',body]);if(held)await held;return{coins:3,level:2,xp:300,achievementsUnlocked:2,achievementsTotal:80,inventoryCount:77,purchaseCount:2};},
 async adminPlayerPurchaseHistory(body){calls.push(['history',body]);return{entries:body.cursor?[{...receipt,id:'receipt2'}]:[receipt],nextCursor:body.cursor?null:'opaque_cursor'};}
}};
vm.runInNewContext(fs.readFileSync(path.join(__dirname,'../painel-admin/player-summary.js'),'utf8'),{window,document,Intl,Date,Set,Boolean});
const flush=()=>new Promise(resolve=>setImmediate(resolve));
module.exports=(async()=>{
 const trigger=new Element('button');await document.emit('invox:open-player-summary',{player:{id:'player1',displayName:'Owner'},trigger});await flush();
 const dialog=document.body.children[0],metrics=dialog.children[2],list=dialog.children[4],more=dialog.children[5];
 assert(dialog.open);assert.equal(metrics.children.length,6);assert.equal(metrics.children[3].children[1].textContent,'2 / 80');
 assert.equal(list.children.length,1);assert.equal(list.children[0].children[0].children[0].textContent,receipt.productName);assert.equal(more.hidden,false);
 await more.emit('click');assert.equal(list.children.length,2);assert.equal(calls.at(-1)[1].cursor,'opaque_cursor');assert(more.hidden);
 await dialog.children[0].children[1].emit('click');assert(!dialog.open);assert(trigger.focused);
 held=new Promise(resolve=>{resolveHeld=resolve;});const waiting=document.emit('invox:open-player-summary',{player:{id:'player2',displayName:'Other'},trigger});
 await flush();await document.emit('invox:admin-clear');resolveHeld();await waiting;await flush();
 assert(!dialog.open);assert.equal(metrics.children.length,0);assert.equal(list.children.length,0);assert.equal(calls.filter(([kind])=>kind==='history').length,2,'Logout must not schedule the late history request');
 const before=calls.length;await document.emit('invox:open-player-summary',{player:{id:'player3'},trigger});assert.equal(calls.length,before,'Cleared admin cannot fetch profiles');
 console.log('Admin profile: six metrics, private history pagination, plain text, focus, late-response/logout guards.');
})();
