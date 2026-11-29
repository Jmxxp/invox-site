(() => {
  'use strict';
  const categories = Object.freeze({
    all: 'Todas as categorias', outfits: 'Conjuntos', profile_icon: 'Ícones de jogador', profile_banner: 'Banners',
    weapon_finish: 'Texturas de arma', knife_shape: 'Modelos de faca', shirt: 'Parte de cima', outer: 'Sobreposição',
    pants: 'Parte de baixo', shoes: 'Calçados', back: 'Costas', head: 'Cabeça', face: 'Rosto', ears: 'Orelhas',
  });
  const names = new Intl.Collator('pt-BR', { numeric: true, sensitivity: 'base' });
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
    }).sort((left,right) => names.compare(left.name,right.name) || names.compare(left.id,right.id));
  }

  async function load(signal) {
    const seen = new Set();
    let after = null;
    let revision = null;
    do {
      const result = await request('admin-cosmetics-list', { query: '', limit: 100, after });
      if (!signal.current()) return;
      if (!Array.isArray(result?.items) || !Number.isSafeInteger(result.catalogRevision) ||
          after !== null && revision !== result.catalogRevision ||
          result.nextCursor !== null && (typeof result.nextCursor !== 'string' || seen.has(result.nextCursor))) {
        throw new Error('O catálogo mudou durante a consulta. Atualize e tente novamente.');
      }
      revision = result.catalogRevision;
      after = result.nextCursor;
      if (after) seen.add(after);
      signal.page(result.items);
    } while (after);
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

  window.AdminCatalog = { categories, request, find, load, dateText, toInputTime, toServerTime };
})();
