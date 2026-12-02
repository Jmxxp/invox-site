(() => {
  'use strict';
  const categories = Object.freeze({
    all: 'Todas as categorias', outfits: 'Conjuntos', profile_icon: 'Ícones de jogador', profile_banner: 'Banners',
    weapon_finish: 'Texturas de arma', knife_shape: 'Modelos de faca', shirt: 'Parte de cima', outer: 'Sobreposição',
    pants: 'Parte de baixo', shoes: 'Calçados', back: 'Costas', head: 'Cabeça', face: 'Rosto', ears: 'Orelhas',
  });
  const names = new Intl.Collator('pt-BR', { numeric: true, sensitivity: 'base' });
  const rarityIds = Object.freeze(['common', 'rare', 'epic', 'mythic', 'legendary']);
  const rarityLabels = Object.freeze({common:'Comum', uncommon:'Comum', rare:'Raro', epic:'Épico', mythic:'Mítico', legendary:'Lendário'});
  let cached = null;
  let loading = null;
  let generation = 0;
  const timeZone = 'America/Sao_Paulo';
  const inputTime = new Intl.DateTimeFormat('en-CA', {
    timeZone, year: 'numeric', month: '2-digit', day: '2-digit',
    hour: '2-digit', minute: '2-digit', hourCycle: 'h23',
  });
  const dateLabel = new Intl.DateTimeFormat('pt-BR', { timeZone, dateStyle: 'short', timeStyle: 'short' });
  const request = (action, body = {}) => window.InvoxBackend.request(action, body, { admin: true });

  function searchText(value) {
    return value.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase();
  }

  function find(items, category, query) {
    const words = searchText(query.trim()).split(/\s+/).filter(Boolean);
    return [...items].filter(item => {
      if (category !== 'all' && category !== item.slot) return false;
      const searchable = searchText(`${item.name} ${item.id} ${categories[item.slot] || ''}`);
      return words.every(word => searchable.includes(word));
    }).sort((left,right) => rarityRank(left.rarity) - rarityRank(right.rarity)
      || names.compare(left.name,right.name) || names.compare(left.id,right.id));
  }

  function rarityRank(value) {
    const rank = rarityIds.indexOf(value === 'uncommon' ? 'common' : value);
    return rank < 0 ? 0 : rank;
  }

  function preview(item, detailed = false) {
    const frame = document.createElement('span');
    frame.className = detailed ? 'catalog-preview catalog-preview-detail' : 'catalog-preview';
    const placeholder = document.createElement('i');
    placeholder.className = 'fa-solid fa-image';
    placeholder.setAttribute('aria-hidden', 'true');
    frame.append(placeholder);
    if (!/^[a-z0-9_-]+$/.test(item.id || '')) return frame;

    const photo = document.createElement('img');
    photo.alt = detailed ? `Prévia de ${item.name}` : '';
    photo.loading = detailed ? 'eager' : 'lazy';
    photo.decoding = 'async';
    photo.addEventListener('error', () => {
      photo.hidden = true;
      placeholder.hidden = false;
    }, { once: true });
    placeholder.hidden = true;
    photo.src = `assets/catalog-previews/${item.id}.webp`;
    frame.append(photo);
    return frame;
  }

  function groupedOptions(items, render) {
    return rarityIds.flatMap((rarity, rank) => {
      const rows = items.filter(item => rarityRank(item.rarity) === rank);
      if (!rows.length) return [];
      const group = document.createElement('optgroup');
      group.label = rarityLabels[rarity];
      group.append(...rows.map(render));
      return [group];
    });
  }

  function invalidate() {
    generation += 1;
    cached = loading = null;
  }

  async function fetchCatalogue(expected) {
    const seen = new Set();
    const items = new Map();
    let after = null;
    let revision = null;
    do {
      const result = await request('admin-cosmetics-list', { query: '', limit: 100, after });
      if (expected !== generation) throw new Error('O catálogo mudou durante a consulta. Atualize e tente novamente.');
      if (!Array.isArray(result?.items) || !Number.isSafeInteger(result.catalogRevision) ||
          after !== null && revision !== result.catalogRevision ||
          result.nextCursor !== null && (typeof result.nextCursor !== 'string' || seen.has(result.nextCursor))) {
        throw new Error('O catálogo mudou durante a consulta. Atualize e tente novamente.');
      }
      revision = result.catalogRevision;
      after = result.nextCursor;
      if (after) seen.add(after);
      for (const item of result.items) items.set(item.id, item);
    } while (after);
    const snapshot = [...items.values()];
    if (expected === generation) cached = snapshot;
    return snapshot;
  }

  async function load(signal) {
    if (!signal.current()) return;
    if (!cached && !loading) {
      const task = { generation };
      loading = task;
      task.promise = fetchCatalogue(generation).finally(() => { if (loading === task) loading = null; });
    }
    const expected = generation;
    const items = cached || await loading.promise;
    if (!signal.current() || expected !== generation) return;
    // One complete snapshot gives every consumer the same global rarity order.
    // Consumers receive copies so form editing cannot mutate the shared cache.
    signal.page(items.map(item => ({...item})));
  }

  function toInputTime(timestamp) {
    if (!Number.isFinite(timestamp)) return '';
    const parts = Object.fromEntries(inputTime.formatToParts(timestamp).map(({type,value}) => [type, value]));
    return `${parts.year}-${parts.month}-${parts.day}T${parts.hour}:${parts.minute}`;
  }

  function toServerTime(value) {
    const wallClock = Date.parse(value + ':00Z');
    if (!Number.isFinite(wallClock)) return null;
    let instant = wallClock;
    for (let attempt = 0; attempt < 2; attempt += 1) {
      const current = toInputTime(instant);
      if (current === value) return new Date(instant).toISOString();
      instant += wallClock - Date.parse(current + ':00Z');
    }
    return toInputTime(instant) === value ? new Date(instant).toISOString() : null;
  }

  function dateText(value) {
    const parsed = Date.parse(value);
    return Number.isFinite(parsed) ? dateLabel.format(parsed) : '—';
  }

  document.addEventListener('invox:catalogue-changed', invalidate);
  document.addEventListener('invox:admin-clear', invalidate);
  window.AdminCatalog = { categories, rarityIds, rarityLabels, rarityRank, groupedOptions, invalidate,
    request, find, load, dateText, toInputTime, toServerTime, preview };
})();
