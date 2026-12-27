// Lo Spogliatoio · free player metadata enrichment worker
// Uses Wikidata + Wikimedia Commons only. It never guesses an identity:
// catalog links and Wikidata matches must be exact; ambiguous cases go to review.
const base = process.env.SUPABASE_URL?.replace(/\/$/, "");
const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
if (!base || !key) throw new Error("Missing SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY secret");

const headers = {
  apikey: key,
  Authorization: `Bearer ${key}`,
  "Content-Type": "application/json",
  Prefer: "return=representation",
};
const sleep = ms => new Promise(r => setTimeout(r, ms));
const norm = s => String(s || "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/[^a-z0-9 ]/g, " ").replace(/\s+/g, " ").trim();

async function db(path, options = {}) {
  const res = await fetch(`${base}/rest/v1/${path}`, { ...options, headers: { ...headers, ...(options.headers || {}) } });
  const body = await res.text();
  if (!res.ok) throw new Error(`Supabase ${res.status}: ${body.slice(0, 500)}`);
  return body ? JSON.parse(body) : [];
}
async function wikidataSearch(name) {
  const url = new URL("https://www.wikidata.org/w/api.php");
  url.search = new URLSearchParams({ action:"wbsearchentities", search:name, language:"en", uselang:"en", type:"item", limit:"8", format:"json" });
  const res = await fetch(url, { headers: { "User-Agent":"LoSpogliatoio/1.0 (free community fantasy football app)" } });
  if (!res.ok) throw new Error(`Wikidata search HTTP ${res.status}`);
  const data = await res.json();
  const exact = (data.search || []).filter(x => norm(x.label) === norm(name));
  return exact.length === 1 ? exact[0] : null;
}
async function entityData(id) {
  const res = await fetch(`https://www.wikidata.org/wiki/Special:EntityData/${encodeURIComponent(id)}.json`, { headers: { "User-Agent":"LoSpogliatoio/1.0 (free community fantasy football app)" } });
  if (!res.ok) throw new Error(`Wikidata entity HTTP ${res.status}`);
  const data = await res.json();
  return data.entities?.[id] || null;
}
function claimValue(entity, property) {
  const c = entity.claims?.[property]?.[0]?.mainsnak?.datavalue?.value;
  return c ?? null;
}
async function commonsPhoto(fileName) {
  if (!fileName) return null;
  const url = new URL("https://commons.wikimedia.org/w/api.php");
  url.search = new URLSearchParams({
    action:"query", format:"json", prop:"imageinfo", iiprop:"url|extmetadata",
    titles:`File:${fileName}`, iiurlwidth:"640"
  });
  const res = await fetch(url, { headers: { "User-Agent":"LoSpogliatoio/1.0 (free community fantasy football app)" } });
  if (!res.ok) throw new Error(`Commons API HTTP ${res.status}`);
  const data = await res.json();
  const page = Object.values(data.query?.pages || {})[0];
  const info = page?.imageinfo?.[0];
  if (!info) return null;
  const meta = info.extmetadata || {};
  const clean = v => String(v?.value || "").replace(/<[^>]*>/g, " ").replace(/\s+/g, " ").trim();
  return {
    url: info.thumburl || info.url,
    license: clean(meta.LicenseShortName) || clean(meta.License) || null,
    attribution: clean(meta.Attribution) || clean(meta.Artist) || null,
    sourceUrl: info.descriptionurl || null
  };
}
async function enrich(item) {
  const name = item.player_name?.trim();
  if (!name) return { status:"needs_review", error:"Nome giocatore mancante" };

  let playerId = item.player_id;
  if (!playerId) {
    const params = new URLSearchParams({ select:"id,name,club", name:`eq.${name}`, limit:"10" });
    const matches = await db(`players?${params}`);
    const exact = matches.filter(p => norm(p.name) === norm(name) &&
      (!item.player_club || !p.club || norm(p.club) === norm(item.player_club)));
    if (exact.length !== 1) return { status:"needs_review", error: exact.length ? "Abbinamento catalogo ambiguo" : "Giocatore non presente nel catalogo: serve verifica" };
    playerId = exact[0].id;
    await db(`roster_entries?id=eq.${encodeURIComponent(item.roster_entry_id)}`, {
      method:"PATCH", body:JSON.stringify({ player_id:playerId })
    });
  }

  const match = await wikidataSearch(name);
  if (!match) return { status:"needs_review", error:"Nessuna corrispondenza Wikidata esatta e univoca" };
  const entity = await entityData(match.id);
  if (!entity) return { status:"needs_review", error:"Scheda Wikidata non disponibile" };

  const birth = claimValue(entity,"P569");
  const country = claimValue(entity,"P27");
  const height = claimValue(entity,"P2048");
  const photoClaim = claimValue(entity,"P18");
  let nationality = null;
  if (country?.id) {
    const countryEntity = await entityData(country.id);
    nationality = countryEntity?.labels?.it?.value || countryEntity?.labels?.en?.value || null;
  }
  const photo = await commonsPhoto(photoClaim);
  const biography = entity.descriptions?.it?.value || entity.descriptions?.en?.value || null;
  const profile = {
    player_id:playerId,
    date_of_birth:birth?.time ? birth.time.slice(1,11) : null,
    nationality,
    height_cm:height?.amount ? Math.round(Number(height.amount.replace("+",""))*100) : null,
    biography,
    data_source:"Wikidata",
    data_source_url:`https://www.wikidata.org/wiki/${match.id}`,
    reference_photo_url:photo?.url || null,
    reference_photo_license:photo?.license || null,
    reference_photo_attribution:photo?.attribution || null,
    portrait_status:photo ? "needs_review" : "unavailable",
    portrait_url:null,
    last_enriched_at:new Date().toISOString(),
    enrichment_error:null,
    updated_at:new Date().toISOString()
  };
  await db("player_profiles?on_conflict=player_id", {
    method:"POST", headers:{ Prefer:"resolution=merge-duplicates,return=representation" },
    body:JSON.stringify(profile)
  });
  return { status:photo ? "needs_review" : "completed", error:photo ? null : "Metadati recuperati; nessuna foto Commons con licenza disponibile" };
}

// Backfill paginato: non fermarsi alle prime 1.000 voci di rosa.
let roster = [];
for (let offset = 0; ; offset += 1000) {
  const page = await db(`roster_entries?select=id,player_id,player_name,player_club,player_role&order=created_at.asc&limit=1000&offset=${offset}`);
  roster.push(...page);
  if (page.length < 1000) break;
}
const namedRoster = roster.filter(x => String(x.player_name || "").trim());
console.log(`Diagnostica rosa: ${roster.length} voci totali, ${namedRoster.length} con player_name`);
if (namedRoster.length) {
  const seed = namedRoster.map(x => ({
    roster_entry_id:x.id, player_id:x.player_id, player_name:x.player_name,
    player_club:x.player_club, player_role:x.player_role
  }));
  await db("player_enrichment_queue?on_conflict=roster_entry_id", {
    method:"POST", headers:{ Prefer:"resolution=ignore-duplicates,return=minimal" },
    body:JSON.stringify(seed)
  });
}
const queueStats = await db("player_enrichment_queue?select=status&limit=5000");
const statusCounts = queueStats.reduce((acc, row) => {
  acc[row.status] = (acc[row.status] || 0) + 1;
  return acc;
}, {});
console.log(`Diagnostica coda: ${JSON.stringify(statusCounts)}`);

const pending = await db("player_enrichment_queue?select=id,roster_entry_id,player_id,player_name,player_club,player_role,attempts&status=eq.pending&order=created_at.asc&limit=20");
console.log(`Queue: ${pending.length} elementi da elaborare`);
let done=0, review=0, failed=0;
for (const item of pending) {
  try {
    await db(`player_enrichment_queue?id=eq.${item.id}`, { method:"PATCH", body:JSON.stringify({status:"processing",attempts:(item.attempts||0)+1,last_error:null,updated_at:new Date().toISOString()}) });
    const result = await enrich(item);
    await db(`player_enrichment_queue?id=eq.${item.id}`, { method:"PATCH", body:JSON.stringify({status:result.status,last_error:result.error,updated_at:new Date().toISOString()}) });
    if (result.status === "needs_review") review++; else done++;
    console.log(`${item.player_name}: ${result.status}${result.error ? " — "+result.error : ""}`);
  } catch (error) {
    failed++;
    const message=String(error).slice(0,700);
    await db(`player_enrichment_queue?id=eq.${item.id}`, { method:"PATCH", body:JSON.stringify({status:"error",last_error:message,updated_at:new Date().toISOString()}) });
    console.error(`${item.player_name}: ERROR ${message}`);
  }
  await sleep(350);
}
console.log(`Fine: ${done} completati, ${review} da verificare, ${failed} errori.`);
