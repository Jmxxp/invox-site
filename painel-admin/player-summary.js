(() => {
  'use strict';
  const api=window.InvoxBackend;
  let generation=0,player=null,trigger=null,cursor=null,loading=false,authorized=Boolean(window.AdminUI?.lastState);
  const dialog=document.createElement('dialog');dialog.className='player-dialog cosmetic-dialog commerce';dialog.id='player-summary-dialog';
  const heading=document.createElement('div');heading.className='cosmetic-heading';
  const title=document.createElement('h2');title.id='player-summary-title';dialog.setAttribute('aria-labelledby',title.id);
  const close=document.createElement('button');close.type='button';close.className='button button-ghost button-small';close.textContent='Fechar';
  heading.append(title,close);dialog.append(heading);
  const status=document.createElement('p');status.className='reward-status';status.setAttribute('role','status');status.setAttribute('aria-live','polite');dialog.append(status);
  const summary=document.createElement('div');summary.className='cosmetic-views';dialog.append(summary);
  const historyTitle=document.createElement('h3');historyTitle.textContent='Histórico de compras';dialog.append(historyTitle);
  const history=document.createElement('ul');history.className='commerce-list';dialog.append(history);
  const more=document.createElement('button');more.type='button';more.className='button button-ghost button-small';more.textContent='Carregar mais compras';more.hidden=true;dialog.append(more);
  document.body.append(dialog);
  const dates=new Intl.DateTimeFormat('pt-BR',{dateStyle:'short',timeStyle:'short',timeZone:'America/Sao_Paulo'});
  const number=new Intl.NumberFormat('pt-BR');const seen=new Set();
  function metric(label,value){const row=document.createElement('div');row.className='player-summary-metric';const name=document.createElement('p'),amount=document.createElement('strong');name.textContent=label;amount.textContent=value;row.append(name,amount);return row;}
  function closeDialog(){generation++;loading=false;player=null;cursor=null;seen.clear();summary.replaceChildren();history.replaceChildren();status.textContent='';more.hidden=true;if(dialog.open)dialog.close();}
  close.addEventListener('click',closeDialog);dialog.addEventListener('cancel',closeDialog);
  dialog.addEventListener('close',()=>{generation++;loading=false;if(authorized&&trigger?.isConnected)trigger.focus();});
  async function purchases(expected,reset=false){
    if(!authorized||!player||loading||(!reset&&!cursor))return;
    loading=true;more.disabled=true;status.textContent='Consultando compras…';const id=player.id,after=reset?null:cursor;
    try{
      const result=await api.adminPlayerPurchaseHistory({playerId:id,limit:30,cursor:after});
      if(expected!==generation)return;
      if(reset){history.replaceChildren();seen.clear();}
      for(const receipt of result.entries){if(seen.has(receipt.id))continue;seen.add(receipt.id);
        const row=document.createElement('li');row.className='commerce-row';const info=document.createElement('div'),name=document.createElement('strong'),detail=document.createElement('small');
        name.textContent=receipt.productName;detail.textContent=`${dates.format(Date.parse(receipt.createdAt))} · ${receipt.itemIds.length} itens · ${receipt.id}`;
        info.append(name,detail);const cost=document.createElement('span');cost.className='commerce-price';cost.textContent=`${number.format(receipt.coins)} moedas`;row.append(info,cost);history.append(row);
      }
      cursor=result.nextCursor&&result.nextCursor!==after?result.nextCursor:null;more.hidden=!cursor;
      status.textContent=seen.size?`${number.format(seen.size)} compras exibidas, mais recentes primeiro.`:'Nenhuma compra com moedas nesta conta.';
    }catch(error){if(expected===generation)status.textContent=error.message||'Não foi possível consultar as compras.';}
    finally{if(expected===generation){loading=false;more.disabled=false;}}
  }
  more.addEventListener('click',()=>purchases(generation));
  document.addEventListener('invox:open-player-summary',async event=>{
    if(!authorized||!event.detail?.player)return;
    generation++;const expected=generation;player=event.detail.player;trigger=event.detail.trigger;cursor=null;loading=false;seen.clear();summary.replaceChildren();history.replaceChildren();more.hidden=true;
    title.textContent=player.displayName||'Perfil do jogador';status.textContent='Consultando perfil…';if(!dialog.open)dialog.showModal();close.focus();
    try{
      const result=await api.adminPlayerSummary({playerId:player.id});if(expected!==generation)return;
      summary.replaceChildren(metric('Moedas',number.format(result.coins)),metric('Nível',number.format(result.level)),metric('XP',number.format(result.xp)),
        metric('Conquistas',`${result.achievementsUnlocked} / ${result.achievementsTotal}`),metric('Itens concedidos',number.format(result.inventoryCount)),metric('Compras',number.format(result.purchaseCount)));
      await purchases(expected,true);
    }catch(error){if(expected===generation)status.textContent=error.message||'Não foi possível consultar o perfil.';}
  });
  document.addEventListener('invox:admin-state',()=>{authorized=true;});
  document.addEventListener('invox:admin-clear',()=>{authorized=false;closeDialog();});
})();
