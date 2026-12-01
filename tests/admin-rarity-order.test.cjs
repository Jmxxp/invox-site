const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),vm=require('node:vm');
class Element{
  constructor(tag='div'){this.tagName=tag;this.children=[];this.listeners=new Map();}
  append(...rows){this.children.push(...rows);}
  addEventListener(name,fn){this.listeners.set(name,[...(this.listeners.get(name)||[]),fn]);}
  emit(name){for(const fn of this.listeners.get(name)||[])fn({});}
}
const document=new Element();document.createElement=tag=>new Element(tag);
const rows=[
  {id:'a_gold',name:'A dourada',slot:'weapon_finish',rarity:'legendary'},
  {id:'b_epic',name:'B arma',slot:'weapon_finish',rarity:'epic'},
  {id:'c_rare',name:'C roupa',slot:'outfits',rarity:'rare'},
  {id:'d_mythic',name:'D cósmica',slot:'weapon_finish',rarity:'mythic'},
  {id:'y_common',name:'Z comum',slot:'weapon_finish',rarity:'common'},
  {id:'z_legacy',name:'A legado',slot:'weapon_finish',rarity:'uncommon'},
];
let calls=0,release;const gate=new Promise(resolve=>release=resolve);
let delayed=true;
const window={InvoxBackend:{async request(action,body,options){
  assert.equal(action,'admin-cosmetics-list');assert.equal(options.admin,true);assert.equal(body.limit,100);assert.equal(body.query,'');calls++;
  if(body.after){assert.equal(body.after,'c_rare');if(delayed)await gate;return {items:rows.slice(3),catalogRevision:7,nextCursor:null};}
  return {items:rows.slice(0,3),catalogRevision:7,nextCursor:'c_rare'};
}}};
vm.runInNewContext(fs.readFileSync(path.join(__dirname,'../painel-admin/cosmetic-catalog.js'),'utf8'),{window,document,Intl,Date,Map,Set,Array});
const catalog=window.AdminCatalog,received=[];
const capture=index=>({current:()=>true,page:items=>{received[index]=items;}});
const normalize=value=>JSON.parse(JSON.stringify(value));
module.exports=(async()=>{
  const one=catalog.load(capture(0)),two=catalog.load(capture(1));
  await new Promise(resolve=>setImmediate(resolve));assert.equal(calls,2,'Concurrent consumers share one ID-paginated request chain');
  assert.equal(received.length,0,'No consumer sees a globally misordered partial page');release();await Promise.all([one,two]);
  const sorted=catalog.find(received[0],'all','');
  assert.deepEqual(normalize(sorted.map(row=>row.id)),['z_legacy','y_common','c_rare','b_epic','d_mythic','a_gold']);
  assert.equal(received[0][5].rarity,'uncommon','Legacy rarity literal is never rewritten');
  const groups=catalog.groupedOptions(sorted,item=>Object.assign(new Element('option'),{value:item.id}));
  assert.deepEqual(normalize(groups.map(group=>group.label)),['Comum','Raro','Épico','Mítico','Lendário']);
  assert.deepEqual(normalize(groups[0].children.map(option=>option.value)),['z_legacy','y_common']);
  assert.deepEqual(normalize(catalog.find(received[0],'weapon_finish','cosmica').map(item=>item.id)),['d_mythic'],'Category and accent-insensitive search stay active');
  received[0][0].rarity='common';await catalog.load(capture(2));assert.equal(calls,2,'Repeated renders/filters/tabs reuse the session snapshot');
  assert.equal(received[2][0].rarity,'legendary','Consumer form edits cannot mutate shared cached metadata');
  rows[0].rarity='rare';document.emit('invox:catalogue-changed');delayed=false;await catalog.load(capture(3));
  assert.equal(calls,4,'A metadata edit invalidates one shared snapshot');
  assert.equal(catalog.find(received[3],'weapon_finish','dourada')[0].rarity,'rare');
  document.emit('invox:admin-clear');await catalog.load(capture(4));assert.equal(calls,6,'Logout clears prior administrator cache');
  let called=false;await catalog.load({current:()=>false,page:()=>called=true});assert.equal(called,false,'Closed consumers cannot receive results');
  console.log('Admin rarity order: global shuffled pages, shared cache, five groups, legacy alias, filters, invalidation and isolation passed.');
})();
