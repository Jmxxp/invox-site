(() => {
  'use strict';
  const pane=document.getElementById('commerce-rewards');if(!pane)return;
  const request=(action,body={})=>window.InvoxBackend.request(action,body,{admin:true});
  const names={common:'Comum',rare:'Raro',epic:'Épico',mythic:'Mítico',legendary:'Lendário'};
  const publicSlots=new Set(['outfits','weapon_finish','knife_shape','profile_icon','profile_banner']);
  const number=new Intl.NumberFormat('pt-BR'),dates=new Intl.DateTimeFormat('pt-BR',{dateStyle:'short',timeStyle:'short',timeZone:'America/Sao_Paulo'});
  let authorized=Boolean(window.AdminUI?.lastState),epoch=0,loaded=false,task=null,config=null,offers=[],catalogue=new Map(),editing=null,selected=[];
  const n=(tag,text='',cls='')=>{const e=document.createElement(tag);e.textContent=text;e.className=cls;return e;};
  const button=(text,fn)=>{const e=n('button',text,'button button-ghost button-small');e.type='button';e.addEventListener('click',fn);return e;};
  function field(label,type='number',min=0,max=1000000){const wrap=n('label','','field-group'),text=n('span',label),input=n('input');input.type=type;if(type==='number'){input.min=min;input.max=max;input.step=1;input.required=true;}wrap.append(text,input);return{wrap,input};}
  function toggle(label){const wrap=n('label','','commerce-toggle'),input=n('input');input.type='checkbox';wrap.append(input,n('span',label));return{wrap,input};}
  function amount(input){const value=input.valueAsNumber;if(!Number.isInteger(value)||value<Number(input.min)||value>Number(input.max))throw Error('Revise os valores numéricos.');return value;}
  function status(node,text){node.textContent=text;}
  function statusNode(){const node=n('p','','reward-status');node.setAttribute('role','status');node.setAttribute('aria-live','polite');return node;}
  function option(value,label){const node=n('option',label);node.value=value;return node;}
  function itemOptions(keep){const rows=window.AdminCatalog.find(catalogue.values(),'all','').filter(item=>item.active&&item.source!=='starter'&&publicSlots.has(item.slot));
    const options=window.AdminCatalog.groupedOptions(rows,item=>option(item.id,item.name));if(keep&&!rows.some(item=>item.id===keep))options.unshift(option(keep,(catalogue.get(keep)?.name||keep)+' · atual indisponível'));
    return [option('','Sem cosmético'),...options];}
  const header=n('div','','commerce-heading');header.append(n('h2','Caixas, calendário e pacotes automáticos'));
  const refresh=button('Atualizar recompensas',()=>load(true));header.append(refresh);pane.append(header);
  const notice=statusNode();pane.append(notice);
  const form=n('form','','settings-card reward-admin-section');form.id='reward-config-form';pane.append(form);
  form.append(n('h3','Caixa Misteriosa'),n('p','As chances são públicas. Cada abertura entrega um prêmio; caixas extras ficam guardadas, sem abertura automática. Esgotado o conjunto não possuído da raridade, o prêmio é convertido nas moedas dessa raridade.','field-hint'));
  const enabled=toggle('Disponibilizar a Caixa Misteriosa'),price=field('Preço de uma caixa','number',1);
  const kindFields=Object.fromEntries([['item','Cosmético (%)'],['coins','Moedas (%)'],['boxes','Caixas extras (%)']].map(([key,label])=>[key,field(label,'number',0,100)]));
  form.append(enabled.wrap);const general=n('div','','reward-admin-fields');general.append(price.wrap,...Object.values(kindFields).map(row=>row.wrap));form.append(general);
  const tierList=n('div','','reward-admin-grid');form.append(tierList);const tierFields=[];
  for(const rarity of Object.keys(names)){const card=n('section','','reward-admin-card');card.append(n('h4',names[rarity]));const weight=field('Chance da raridade (%)','number',0,100),coins=field('Prêmio em moedas','number',100,5000),boxes=field('Caixas extras','number',1,5);
    card.append(weight.wrap,coins.wrap,boxes.wrap);tierList.append(card);tierFields.push({rarity,weight,coins,boxes});}
  form.append(n('h3','Sete presentes diários'),n('p','Um resgate por dia de Brasília. Dias sem entrar não zeram o progresso. Após o sétimo presente, o ciclo recomeça.','field-hint'));
  const calendarEnabled=toggle('Ativar calendário de presentes');form.append(calendarEnabled.wrap);const days=n('div','','reward-admin-grid');form.append(days);const dayFields=[];
  for(let index=1;index<=7;index++){const card=n('section','','reward-admin-card');card.append(n('h4','Presente '+index));const coins=field('Moedas'),xp=field('XP'),boxes=field('Caixas','number',0,5),item=n('select');item.setAttribute('aria-label','Cosmético do presente '+index);
    card.append(coins.wrap,xp.wrap,boxes.wrap,n('label','Cosmético opcional'),item);days.append(card);dayFields.push({index,coins,xp,boxes,item});}
  const configNotice=statusNode(),save=n('button','Salvar calendário e caixa','button button-primary');save.type='submit';form.append(configNotice,save);
  let configKey=null,configRequest=null;
  function showConfig(){if(!config)return;const box=config.boxConfig;enabled.input.checked=box.enabled;price.input.value=box.price;
    for(const[key,row]of Object.entries(kindFields))row.input.value=box.kindWeights[key];
    for(const[row,index]of tierFields.map((row,index)=>[row,index]))for(const key of['weight','coins','boxes'])row[key].input.value=box.tiers[index][key];
    calendarEnabled.input.checked=config.calendar.enabled;for(const[row,index]of dayFields.map((row,index)=>[row,index])){const step=config.calendar.steps[index];for(const key of['coins','xp','boxes'])row[key].input.value=step[key];row.item.replaceChildren(...itemOptions(step.itemId));row.item.value=step.itemId||'';}}
  function configPayload(){const kinds=Object.fromEntries(Object.entries(kindFields).map(([key,row])=>[key,amount(row.input)])),tiers=tierFields.map(row=>({rarity:row.rarity,weight:amount(row.weight.input),coins:amount(row.coins.input),boxes:amount(row.boxes.input)}));
    if(Object.values(kinds).reduce((a,b)=>a+b,0)!==100||tiers.reduce((sum,row)=>sum+row.weight,0)!==100)throw Error('As chances de tipos e de raridades precisam somar 100% em cada grupo.');
    const steps=dayFields.map(row=>({index:row.index,coins:amount(row.coins.input),xp:amount(row.xp.input),boxes:amount(row.boxes.input),itemId:row.item.value||null}));
    if(steps.some(row=>!(row.coins||row.xp||row.boxes||row.itemId)))throw Error('Cada presente precisa ter uma recompensa.');
    return{expectedRevision:config.revision,boxConfig:{enabled:enabled.input.checked,price:amount(price.input),kindWeights:kinds,tiers},calendar:{enabled:calendarEnabled.input.checked,steps}};}
  async function write(action,body,field,apply){if(!authorized||task)return;const token={epoch};task=token;save.disabled=refresh.disabled=true;status(field,'Salvando…');
    try{const result=await request(action,body);if(task!==token||token.epoch!==epoch)return;apply(result);status(field,'Alterações salvas.');}
    catch(error){if(task===token)status(field,error.message||'Não foi possível salvar.');}
    finally{if(task===token){task=null;save.disabled=refresh.disabled=false;}}}
  form.addEventListener('submit',event=>{event.preventDefault();if(!loaded||!form.reportValidity())return;let body;try{body=configPayload();}catch(error){status(configNotice,error.message);return;}
    const key=JSON.stringify(body);if(key!==configKey){configKey=key;configRequest=crypto.randomUUID();}
    write('admin-rewards-config-set',{...body,requestId:configRequest},configNotice,result=>{config=result;configKey=configRequest=null;showConfig();});});

  const bundleSection=n('section','','settings-card reward-admin-section');bundleSection.append(n('h3','Pacotes automáticos'),n('p','Nos novos pacotes, o desconto é aplicado sobre a soma dos preços atuais de todos os itens. Uma conta recebe apenas os itens que ainda não possui. Pacotes manuais continuam na área Pacotes.','field-hint'));
  bundleSection.append(button('Novo pacote automático',()=>edit(null)));const bundleList=n('ul','','commerce-list');bundleSection.append(bundleList);pane.append(bundleSection);
  const bundleForm=n('form','','reward-admin-card');bundleForm.hidden=true;bundleSection.append(bundleForm);
  const title=field('Nome do pacote','text'),discount=field('Desconto (%)','number',1,90),active=toggle('Disponibilizar pacote');bundleForm.append(title.wrap,discount.wrap,active.wrap);
  const start=field('Início (Brasília)','datetime-local'),end=field('Fim (Brasília)','datetime-local');bundleForm.append(start.wrap,end.wrap);
  const picker=n('select');picker.setAttribute('aria-label','Adicionar cosmético ao pacote');const add=button('Adicionar item',()=>{if(picker.value&&!selected.includes(picker.value)&&selected.length<20){selected.push(picker.value);renderSelection();}});
  bundleForm.append(picker,add);const selectedList=n('ul','','commerce-list');bundleForm.append(selectedList);const bundleNotice=statusNode(),bundleSave=n('button','Salvar pacote','button button-primary');bundleSave.type='submit';bundleForm.append(bundleNotice,bundleSave,button('Cancelar edição',()=>{bundleForm.hidden=true;}));
  let bundleKey=null,bundleRequest=null;
  function renderBundles(){bundleList.replaceChildren(...offers.map(offer=>{const row=n('li','','commerce-row'),copy=n('div');copy.append(n('strong',offer.title),n('small',`${offer.itemIds.length} itens · ${offer.discountPercent}% ${offer.pricingMode==='bundle_discount'?'sobre o valor total':'de desconto (cálculo legado)'} · ${offer.active?'Disponível':'Desativado'}`));row.append(copy,button('Editar',()=>edit(offer)));return row;}));}
  function renderSelection(){picker.replaceChildren(...itemOptions(null));selectedList.replaceChildren(...selected.map(id=>{const row=n('li','','reward-selected-item');row.append(n('span',catalogue.get(id)?.name||id),button('Remover',()=>{selected=selected.filter(value=>value!==id);renderSelection();}));return row;}));}
  function edit(offer){editing=offer;selected=offer?.itemIds.slice()||[];title.input.value=offer?.title||'';discount.input.value=offer?.discountPercent||30;active.input.checked=offer?.active===true;
    start.input.value=window.AdminCatalog.toInputTime(Date.parse(offer?.startsAt));end.input.value=window.AdminCatalog.toInputTime(Date.parse(offer?.endsAt));bundleForm.hidden=false;bundleKey=bundleRequest=null;status(bundleNotice,'');renderSelection();title.input.focus();}
  bundleForm.addEventListener('submit',event=>{event.preventDefault();if(!bundleForm.reportValidity())return;if(selected.length<2||selected.length>20){status(bundleNotice,'Selecione de 2 a 20 itens.');return;}
    const body={id:editing?.id||null,expectedUpdatedAt:editing?.updatedAt||null,title:title.input.value.trim(),itemIds:selected.slice(),discountPercent:amount(discount.input),active:active.input.checked,
      startsAt:window.AdminCatalog.toServerTime(start.input.value),endsAt:window.AdminCatalog.toServerTime(end.input.value)};
    const key=JSON.stringify(body);if(key!==bundleKey){bundleKey=key;bundleRequest=crypto.randomUUID();}
    write('admin-curated-bundle-save',{...body,requestId:bundleRequest},bundleNotice,result=>{offers=offers.filter(row=>row.id!==result.offer.id);offers.unshift(result.offer);renderBundles();edit(result.offer);});});
  async function load(force=false){if(!authorized||task||loaded&&!force)return;const token={epoch};task=token;refresh.disabled=save.disabled=true;status(notice,'Consultando recompensas…');const items=new Map();
    try{const[state,bundles]=await Promise.all([request('admin-rewards-state'),request('admin-curated-bundles-state'),window.AdminCatalog.load({current:()=>task===token,page:rows=>rows.forEach(row=>items.set(row.id,row))})]);
      if(task!==token||epoch!==token.epoch)return;config=state;offers=bundles.offers;catalogue=items;loaded=true;showConfig();renderBundles();status(notice,'');}
    catch(error){if(task===token)status(notice,error.message||'Não foi possível consultar as recompensas.');}
    finally{if(task===token){task=null;refresh.disabled=false;save.disabled=!loaded;}}}

  const dialog=n('dialog','','player-dialog cosmetic-dialog commerce');dialog.id='admin-player-rewards-dialog';const heading=n('div','','cosmetic-heading'),playerTitle=n('h2','Caixas do jogador'),close=button('Fechar',()=>dialog.close());heading.append(playerTitle,close);dialog.append(heading);document.body.append(dialog);
  const playerBalance=n('p','','field-hint'),adjust=n('form','','reward-admin-card'),delta=field('Adicionar ou retirar caixas','number',-1000000,1000000),reason=field('Motivo','text'),adjustSave=n('button','Aplicar ajuste','button button-primary');adjustSave.type='submit';reason.input.maxLength=240;adjust.append(delta.wrap,reason.wrap,adjustSave);
  const playerNotice=statusNode(),history=n('ul','','commerce-list'),more=button('Carregar mais',()=>readHistory());dialog.append(playerBalance,adjust,playerNotice,n('h3','Histórico de recompensas'),history,more);more.hidden=true;
  let player=null,playerEpoch=0,playerBusy=false,cursor=null,seen=new Set(),adjustKey=null,adjustRequest=null;
  function showBalance(state){playerBalance.textContent=`${number.format(state.boxes)} caixas · ${number.format(state.coins)} moedas · Nível ${state.level} · ${number.format(state.bonusXp)} XP bônus`+(state.pity?` · Lendário garantido em ${state.pity.remaining} abertura${state.pity.remaining===1?'':'s'}`:'');}
  async function readHistory(reset=false){if(!player||!authorized||playerBusy||!reset&&!cursor)return;const generation=playerEpoch;playerBusy=true;more.disabled=true;
    try{const result=await request('admin-rewards-history',{playerId:player.id,limit:20,cursor:reset?null:cursor});if(generation!==playerEpoch)return;
      if(reset){history.replaceChildren();seen.clear();}for(const entry of result.entries){if(seen.has(entry.id))continue;seen.add(entry.id);const row=n('li','','commerce-row'),copy=n('div');copy.append(n('strong',({box_buy:'Compra de caixa',box_open:'Abertura de caixa',calendar_claim:'Presente diário'})[entry.action]),n('small',dates.format(Date.parse(entry.createdAt))));
        const detail=entry.rewards.map(reward=>reward.kind==='item'?(catalogue.get(reward.itemId)?.name||reward.itemId):`${reward.amount} ${reward.kind==='coins'?'moedas':reward.kind==='xp'?'XP':'caixas'}`).join(' · ');row.append(copy,n('span',detail,'field-hint'));history.append(row);}
      cursor=result.nextCursor||null;more.hidden=!cursor;}
    catch(error){if(generation===playerEpoch)status(playerNotice,error.message||'Não foi possível carregar o histórico.');}
    finally{if(generation===playerEpoch){playerBusy=false;more.disabled=false;}}}
  document.addEventListener('invox:open-player-rewards',async event=>{if(!authorized||!event.detail?.player)return;playerEpoch++;const generation=playerEpoch;player=event.detail.player;cursor=null;seen.clear();history.replaceChildren();playerBalance.textContent='';playerBusy=true;more.hidden=true;delta.input.value=0;reason.input.value='';playerTitle.textContent='Caixas · '+player.displayName;status(playerNotice,'Consultando conta…');if(!dialog.open)dialog.showModal();close.focus();
    try{const result=await request('admin-rewards-player-state',{playerId:player.id});if(generation!==playerEpoch)return;showBalance(result);status(playerNotice,'');playerBusy=false;await readHistory(true);}
    catch(error){if(generation===playerEpoch){status(playerNotice,error.message||'Não foi possível consultar a conta.');playerBusy=false;}}});
  adjust.addEventListener('submit',async event=>{event.preventDefault();if(!authorized||!player||playerBusy||!adjust.reportValidity())return;const value=amount(delta.input);if(!value||!reason.input.value.trim()){status(playerNotice,'Informe a quantidade e um motivo.');return;}
    const body={playerId:player.id,delta:value,reason:reason.input.value.trim()},key=JSON.stringify(body);if(key!==adjustKey){adjustKey=key;adjustRequest=crypto.randomUUID();}const generation=playerEpoch;playerBusy=true;adjustSave.disabled=true;status(playerNotice,'Aplicando ajuste…');
    try{const result=await request('admin-rewards-boxes-adjust',{...body,requestId:adjustRequest});if(generation!==playerEpoch)return;showBalance(result);adjustKey=adjustRequest=null;status(playerNotice,'Caixas ajustadas.');}
    catch(error){if(generation===playerEpoch)status(playerNotice,error.message||'Não foi possível ajustar.');}
    finally{if(generation===playerEpoch){playerBusy=false;adjustSave.disabled=false;}}});
  function clearPlayerFields(){playerTitle.textContent='Caixas do jogador';playerBalance.textContent='';reason.input.value='';delta.input.value=0;status(playerNotice,'');}
  dialog.addEventListener('close',()=>{playerEpoch++;playerBusy=false;player=null;cursor=null;seen.clear();history.replaceChildren();adjustSave.disabled=false;clearPlayerFields();});
  document.addEventListener('invox:rewards-open',()=>load());document.addEventListener('invox:admin-state',()=>{authorized=true;});
  document.addEventListener('invox:admin-clear',()=>{epoch++;playerEpoch++;authorized=loaded=false;task=null;config=null;offers=[];catalogue.clear();editing=null;selected=[];bundleKey=bundleRequest=adjustKey=adjustRequest=null;renderBundles();form.reset();bundleForm.reset();bundleForm.hidden=true;status(notice,'');status(configNotice,'');clearPlayerFields();if(dialog.open)dialog.close();});
})();
