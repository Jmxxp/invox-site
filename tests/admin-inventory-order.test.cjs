const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),vm=require('node:vm');
class Element{
  constructor(tag='div'){this.tagName=tag;this.children=[];this.listeners=new Map();this.value='';this.open=false;this.dataset={};this.isConnected=true;}
  get childNodes(){return this.children;}setAttribute(){}append(...nodes){this.children.push(...nodes);}replaceChildren(...nodes){this.children=nodes;}
  addEventListener(name,fn){this.listeners.set(name,[...(this.listeners.get(name)||[]),fn]);}
  emit(name,detail){return Promise.all((this.listeners.get(name)||[]).map(fn=>fn({detail,preventDefault(){}})));}
  dispatchEvent(event){this.emit(event.type,event.detail);}querySelector(){return this.children[0]||new Element('option');}
  reportValidity(){return true;}scrollIntoView(){}focus(){}showModal(){this.open=true;}close(){this.open=false;this.emit('close');}
}
const html=fs.readFileSync(path.join(__dirname,'../painel-admin/index.html'),'utf8');
const elements=new Map([...html.matchAll(/\bid="([^"]+)"/g)].map(row=>[row[1],new Element()]));
const document=new Element();document.getElementById=id=>elements.get(id);document.createElement=tag=>new Element(tag);document.createTextNode=text=>Object.assign(new Element('text'),{textContent:text});
const ui=id=>elements.get('cosmetic-'+id);ui('search').append(new Element('button'));
const items=[['a_epic','Épico','epic'],['b_mythic','Mítico','mythic'],['c_legendary','Lendário','legendary'],['x_legacy','Legado','uncommon'],['y_rare','Raro','rare'],['z_common','Comum','common']]
  .map(([id,name,rarity])=>({id,name:'Arma '+name,rarity,source:'store',slot:'weapon_finish',active:true}));
let calls=0;
const window={AdminUI:{lastState:{},toast(){}},InvoxBackend:{
  async request(action,body){assert.equal(action,'admin-cosmetics-list');calls++;return body.after?{items:items.slice(3),catalogRevision:3,nextCursor:null}:{items:items.slice(0,3),catalogRevision:3,nextCursor:'c_legendary'};},
  async adminPlayerCosmetics(){return {items:[...items].reverse()};},
  async adminCosmeticUpdate(body){const item=items.find(item=>item.id===body.itemId);item.rarity=body.rarity;return {item:{...item},changed:true,replayed:false};}
}};
const sandbox={window,document,Intl,Date,Map,Set,Array,crypto:{randomUUID:()=> '10000000-0000-4000-8000-000000000001'},CustomEvent:class{constructor(type,data={}){this.type=type;this.detail=data.detail;}}};
for(const name of ['cosmetic-catalog.js','player-inventory.js'])vm.runInNewContext(fs.readFileSync(path.join(__dirname,'../painel-admin/'+name),'utf8'),sandbox);
const flush=()=>new Promise(resolve=>setImmediate(resolve));
const itemId=row=>row.children[0].children[1].children[1].textContent;
const ids=field=>ui(field).children.map(itemId);
module.exports=(async()=>{
  await document.emit('invox:open-cosmetic-inventory',{player:{id:'player',displayName:'QA'},trigger:new Element('button')});await flush();
  const expected=['z_common','x_legacy','y_rare','a_epic','b_mythic','c_legendary'];
  assert.deepEqual(ids('results'),expected,'Catalogue is globally sorted across original ID pages');
  assert.deepEqual(ids('owned-list'),expected,'Owned items use the same canonical order');
  for(const field of ['results','owned-list'])for(const row of ui(field).children){
    const image=row.children[0].children[0].children[1];
    assert.equal(image.src,`assets/catalog-previews/${itemId(row)}.webp`);
    assert.equal(image.loading,'lazy');
  }
  assert.equal(ui('more').hidden,true,'No ID-page button can expose misleading partial rarity groups');
  assert.equal(calls,2);
  ui('query').value='arma';await ui('search').emit('submit');await flush();assert.equal(calls,2,'Filter queries reuse the loaded session catalogue');
  const row=ui('results').children.find(row=>itemId(row)==='a_epic');
  await row.children[1].children.at(-1).emit('click');
  ui('rarity').value='common';ui('source').value='store';ui('active').checked=true;
  await ui('action-form').emit('submit');
  assert.equal(ui('query').value,'arma','Editing preserves the active filter');
  assert.deepEqual(ids('results').slice(0,3),['z_common','a_epic','x_legacy'],'Edited item moves into the shared common tier by name');
  assert.deepEqual(ids('owned-list').slice(0,3),['z_common','a_epic','x_legacy'],'Owned metadata is updated and reordered too');
  console.log('Admin inventory order: all pages, owned/catalogue lists, cached search and edit reordering passed.');
})();
