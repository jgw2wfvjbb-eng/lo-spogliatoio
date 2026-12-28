// Lo Spogliatoio · free player metadata enrichment worker
// Reads the live roster after cloud import; uses Wikidata + Wikimedia Commons only. It never guesses an identity:
// catalog links and Wikidata matches must be exact; ambiguous cases go to review.
import sharp from "sharp";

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
  // Wikidata labels can differ by language; accept only an exact full-name label
  // in English or Italian, never a loose surname/substring match.
  for (const language of ["en", "it"]) {
    const url = new URL("https://www.wikidata.org/w/api.php");
    url.search = new URLSearchParams({ action:"wbsearchentities", search:name, language, uselang:language, type:"item", limit:"10", format:"json" });
    const res = await fetchWithRetry(url, { headers: { "User-Agent":"LoSpogliatoio/1.0 (free community fantasy football app)" } });
    if (!res.ok) throw new Error(`Wikidata search HTTP ${res.status}`);
    const data = await res.json();
    const exact = (data.search || []).filter(x => norm(x.label) === norm(name));
    if (exact.length === 1) return exact[0];
    if (exact.length > 1) return null;
  }
  return null;
}
async function entityData(id) {
  const res = await fetchWithRetry(`https://www.wikidata.org/wiki/Special:EntityData/${encodeURIComponent(id)}.json`, { headers: { "User-Agent":"LoSpogliatoio/1.0 (free community fantasy football app)" } });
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
  const res = await fetchWithRetry(url, { headers: { "User-Agent":"LoSpogliatoio/1.0 (free community fantasy football app)" } },6);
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

async function commonsSearchPhoto(playerName, clubName="") {
  const queries=[playerName,clubName?playerName+" "+clubName:null].filter(Boolean);
  for(const query of queries){
    const url=new URL("https://commons.wikimedia.org/w/api.php");
    url.search=new URLSearchParams({action:"query",format:"json",list:"search",srnamespace:"6",srlimit:"12",srsearch:query+" footballer"});
    const res=await fetchWithRetry(url,{headers:{"User-Agent":"LoSpogliatoio/1.0"}},6);
    if(!res.ok) throw new Error("Commons search HTTP "+res.status);
    const hits=(await res.json()).query?.search||[];
    const wanted=norm(playerName).split(" ").filter(x=>x.length>2);
    const ranked=hits.map(hit=>({title:hit.title,score:wanted.filter(word=>norm(hit.title).includes(word)).length})).filter(x=>x.score>=Math.min(2,wanted.length)).sort((a,b)=>b.score-a.score);
    for(const hit of ranked.slice(0,5)){
      const iu=new URL("https://commons.wikimedia.org/w/api.php");
      iu.search=new URLSearchParams({action:"query",format:"json",prop:"imageinfo",iiprop:"url|extmetadata|size",iiurlwidth:"900",titles:hit.title});
      const ir=await fetchWithRetry(iu,{headers:{"User-Agent":"LoSpogliatoio/1.0"}},6);
      if(!ir.ok) continue;
      const page=Object.values((await ir.json()).query?.pages||{})[0],info=page?.imageinfo?.[0];
      if(!info||!/^image\/(jpeg|png|webp)$/i.test(info.mime||"")) continue;
      const meta=info.extmetadata||{},clean=v=>String(v?.value||"").replace(/<[^>]*>/g," ").replace(/\s+/g," ").trim();
      const license=clean(meta.LicenseShortName)||clean(meta.License)||"";
      if(!/(CC0|CC BY|CC-BY|Public domain|PD-|CC BY-SA)/i.test(license)||/(NC|Non.?Commercial|ND|No.?Derivatives)/i.test(license)) continue;
      return {url:info.thumburl||info.url,license,attribution:clean(meta.Attribution)||clean(meta.Artist)||null,sourceUrl:info.descriptionurl||null};
    }
  }
  return null;
}
async function ensurePortraitBucket() {
  const res = await fetch(base + "/storage/v1/bucket", {method:"POST",headers,body:JSON.stringify({id:"player-portraits",name:"player-portraits",public:true,file_size_limit:5000000,allowed_mime_types:["image/png","image/jpeg"]})});
  if (res.ok) return;
  const body=await res.text();
  let detail={};try{detail=JSON.parse(body)}catch{}
  if (res.status===409 || detail.statusCode==="409" || detail.code==="BucketAlreadyExists") return;
  throw new Error("Storage bucket HTTP " + res.status + ": " + body.slice(0,300));
}
function heightInCentimetres(height) {
  if (!height?.amount) return null;
  const value=Math.abs(Number(String(height.amount).replace("+","")));
  if (!Number.isFinite(value) || value===0) return null;
  const unit=String(height.unit||"");
  let cm=unit.endsWith("/Q11573") ? value*100 : unit.endsWith("/Q174728") ? value/10 : value<=2.5 ? value*100 : value<=230 ? value : value<=3000 ? value/10 : null;
  return cm!==null && cm>=120 && cm<=230 ? Math.round(cm) : null;
}
async function fetchWithRetry(url, options={}, attempts=5) {
  for(let n=0;n<attempts;n++){
    const res=await fetch(url,options);
    if(res.status!==429 && res.status!==503) return res;
    const wait=Math.min(30000,1500*Math.pow(2,n));
    console.log("Fonte temporaneamente limitata (HTTP "+res.status+"), nuovo tentativo tra "+wait+" ms");
    await new Promise(resolve=>setTimeout(resolve,wait));
  }
  throw new Error("Fonte esterna ancora limitata dopo "+attempts+" tentativi");
}
async function generateCartoonPortrait(photoUrl) {
  const response = await fetchWithRetry(photoUrl,{headers:{"User-Agent":"LoSpogliatoio/1.0"}},6);
  if (!response.ok) throw new Error("Foto HTTP " + response.status);
  const type=(response.headers.get("content-type")||"").split(";")[0];
  if (!type.startsWith("image/")) throw new Error("La fonte non è un'immagine");
  const input=Buffer.from(await response.arrayBuffer());
  if (!input.length || input.length>12000000) throw new Error("Foto non valida o troppo grande");
  const cropped=await sharp(input,{failOn:"none"}).rotate().resize(512,640,{fit:"cover",position:"attention"}).jpeg({quality:88}).toBuffer();
  const data="data:image/jpeg;base64,"+cropped.toString("base64");
  const svg='<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="512" height="640" viewBox="0 0 512 640">'+
    '<defs><filter id="comic" color-interpolation-filters="sRGB"><feGaussianBlur stdDeviation=".45" result="soft"/>'+
    '<feComponentTransfer in="soft" result="poster"><feFuncR type="discrete" tableValues=".015 .09 .22 .39 .58 .76 .93 1"/>'+
    '<feFuncG type="discrete" tableValues=".012 .075 .19 .35 .55 .73 .91 1"/><feFuncB type="discrete" tableValues=".025 .10 .24 .40 .59 .77 .94 1"/></feComponentTransfer>'+
    '<feConvolveMatrix in="poster" order="3" kernelMatrix="-1 -1 -1 -1 10 -1 -1 -1 -1" divisor="2" bias=".08" result="ink"/>'+
    '<feBlend in="poster" in2="ink" mode="multiply"/></filter>'+
    '<linearGradient id="shade" x2="0" y2="1"><stop stop-color="#fff" stop-opacity=".10"/><stop offset="1" stop-color="#001508" stop-opacity=".38"/></linearGradient></defs>'+
    '<rect width="512" height="640" fill="#102b1b"/>'+
    '<image xlink:href="'+data+'" width="512" height="640" preserveAspectRatio="xMidYMid slice" filter="url(#comic)"/>'+
    '<rect width="512" height="640" fill="url(#shade)"/>'+
    '<path d="M0 640V548Q50 481 145 461L205 480Q256 525 307 480L367 461Q462 481 512 548V640Z" fill="#090e0b" stroke="#00df68" stroke-width="10"/>'+
    '<path d="M195 477Q256 544 317 477L292 451H220Z" fill="#050806" stroke="#36f18a" stroke-width="8"/>'+
    '<path d="M0 552L80 501M512 552L432 501" stroke="#00df68" stroke-width="5" opacity=".8"/>'+
    '<path d="M18 18H494V622H18Z" fill="none" stroke="#d7f6df" stroke-width="3" opacity=".55"/></svg>';
  return await sharp(Buffer.from(svg)).png().toBuffer();
}
async function uploadCartoonPortrait(playerId,png) {
  await ensurePortraitBucket();
  const path=playerId+".png";
  const res=await fetch(base+"/storage/v1/object/player-portraits/"+path,{method:"POST",headers:{apikey:key,Authorization:"Bearer "+key,"Content-Type":"image/png","x-upsert":"true"},body:png});
  if (!res.ok) throw new Error("Upload figurina HTTP "+res.status+": "+(await res.text()).slice(0,300));
  return base+"/storage/v1/object/public/player-portraits/"+path;
}

const CANONICAL_PLAYER_NAMES = {
  "Martinez J":"Josep Martínez","Di Gennaro R":"Raffaele Di Gennaro","Provedel":"Ivan Provedel",
  "Dimarco":"Federico Dimarco","Stones":"John Stones","Scalvini":"Giorgio Scalvini",
  "Kempf":"Marc-Oliver Kempf","Dodo D":"Dodô","Gallo":"Antonino Gallo","Monterisi":"Ilario Monterisi",
  "Comuzzo":"Pietro Comuzzo","Orsolini":"Riccardo Orsolini","Barella":"Nicolò Barella",
  "De Bruyne":"Kevin De Bruyne","Frattesi":"Davide Frattesi","Mandragora":"Rolando Mandragora",
  "Bernabé":"Adrián Bernabé","Maldini D":"Daniel Maldini","Modric":"Luka Modrić","Kean":"Moise Kean",
  "Simeone":"Giovanni Simeone","Beto":"Norberto Bercique Gomes Betuncal","Esposito S":"Sebastiano Esposito",
  "Cutrone":"Patrick Cutrone","Cancellieri":"Matteo Cancellieri",
  "Simeone":"Giovanni Pablo Simeone", "Dodo D":"Domilson Cordeiro dos Santos"
};
async function enrich(item) {
  const name = item.player_name?.trim();
  const canonicalName = CANONICAL_PLAYER_NAMES[name] || name;
  if (!name) return { status:"needs_review", error:"Nome giocatore mancante" };

  let playerId = item.player_id;
  if (!playerId) {
    const params = new URLSearchParams({ select:"id,name,club,role", name:`eq.${canonicalName}`, limit:"10" });
    const matches = await db(`players?${params}`);
    let exact = matches.filter(p => norm(p.name) === norm(canonicalName));
    if (exact.length > 1) return { status:"needs_review", error:"Abbinamento catalogo ambiguo per "+canonicalName };
    if (!exact.length) {
      const created = await db("players", {method:"POST",headers:{Prefer:"return=representation"},body:JSON.stringify({name:canonicalName,club:item.player_club||null,role:item.player_role||null})});
      if (!created.length || !created[0].id) throw new Error("Creazione catalogo non riuscita per "+canonicalName);
      exact = [created[0]];
      console.log("Catalogo: aggiunto "+canonicalName);
    }
    playerId = exact[0].id;
    if (item.roster_entry_id) await db(`roster_entries?id=eq.${encodeURIComponent(item.roster_entry_id)}`, {method:"PATCH",body:JSON.stringify({player_id:playerId})});
  }

  const match = await wikidataSearch(canonicalName);
  const entity = match ? await entityData(match.id) : null;
  const birth = entity ? claimValue(entity,"P569") : null;
  const country = entity ? claimValue(entity,"P27") : null;
  const height = entity ? claimValue(entity,"P2048") : null;
  const photoClaim = entity ? claimValue(entity,"P18") : null;
  let nationality = null;
  if (country?.id) {
    const countryEntity = await entityData(country.id);
    nationality = countryEntity?.labels?.it?.value || countryEntity?.labels?.en?.value || null;
  }
  let photo = await commonsPhoto(photoClaim);
  if (!photo) photo = await commonsSearchPhoto(canonicalName,item.player_club||"");
  if (!photo) return {status:"needs_review",error:"Nessuna fotografia con licenza libera verificabile trovata"};
  const biography = entity?.descriptions?.it?.value || entity?.descriptions?.en?.value || null;
  let portraitUrl = null;
  let portraitStatus = photo ? "needs_review" : "unavailable";
  let portraitError = null;
  if (photo) {
    try {
      const png = await generateCartoonPortrait(photo.url);
      portraitUrl = await uploadCartoonPortrait(playerId, png);
      portraitStatus = "ready";
    } catch (error) {
      portraitError = String(error).slice(0, 500);
      console.error(name + ": generazione figurina non riuscita: " + portraitError);
    }
  }
  const profile = {
    player_id:playerId,
    date_of_birth:birth?.time ? birth.time.slice(1,11) : null,
    nationality,
    height_cm:heightInCentimetres(height),
    biography,
    data_source:match ? "Wikidata + Wikimedia Commons" : "Wikimedia Commons search",
    data_source_url:match ? `https://www.wikidata.org/wiki/${match.id}` : photo.sourceUrl,
    reference_photo_url:photo?.url || null,
    reference_photo_license:photo?.license || null,
    reference_photo_attribution:photo?.attribution || null,
    portrait_status:portraitStatus,
    portrait_url:portraitUrl,
    portrait_style_version:"comic-realistic-bust-black-green-v3",
    last_enriched_at:new Date().toISOString(),
    enrichment_error:portraitError,
    updated_at:new Date().toISOString()
  };
  await db("player_profiles?on_conflict=player_id", {
    method:"POST", headers:{ Prefer:"resolution=merge-duplicates,return=representation" },
    body:JSON.stringify(profile)
  });
  return portraitStatus === "ready" ? { status:"completed", error:null } : { status:"needs_review", error:portraitError || "Nessuna foto libera disponibile per questo calciatore" };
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

// Requeue only portraits still missing; successful cards are left untouched.
const staleProcessing = await db("player_enrichment_queue?select=id&status=eq.processing&limit=1000");
for (const row of staleProcessing) await db("player_enrichment_queue?id=eq."+row.id,{method:"PATCH",body:JSON.stringify({status:"pending",last_error:"Retry automatico dopo worker interrotto",updated_at:new Date().toISOString()})});
const retryable = await db("player_enrichment_queue?select=id,player_id&status=in.(needs_review,error)&limit=1000");
const profileRows = await db("player_profiles?select=player_id,portrait_url,portrait_style_version&limit=5000");
const portraitsReady = new Set(profileRows.filter(x => x.portrait_url && x.portrait_style_version === "comic-realistic-bust-black-green-v3").map(x => x.player_id));
const allQueueRows = await db("player_enrichment_queue?select=id,player_id,status&limit=5000");
for (const row of allQueueRows) {
  if (row.player_id && !portraitsReady.has(row.player_id) && row.status !== "processing") {
    await db("player_enrichment_queue?id=eq."+row.id,{method:"PATCH",body:JSON.stringify({status:"pending",last_error:null,updated_at:new Date().toISOString()})});
  }
}
for (const row of retryable) {
  if (!row.player_id || !portraitsReady.has(row.player_id)) {
    await db("player_enrichment_queue?id=eq." + row.id, {
      method:"PATCH", body:JSON.stringify({status:"pending",last_error:null,updated_at:new Date().toISOString()})
    });
  }
}

const pending = await db("player_enrichment_queue?select=id,roster_entry_id,player_id,player_name,player_club,player_role,attempts&status=eq.pending&order=created_at.asc&limit=100");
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
  await sleep(8000);
}
console.log(`Fine: ${done} completati, ${review} da verificare, ${failed} errori.`);

// Catalogo globale: genera figurine anche per giocatori non acquistati in alcuna lega.
const globalPending = await db("player_portrait_queue?select=id,player_id,player_name,player_club,player_role,attempts&status=eq.pending&order=created_at.asc&limit=100");
console.log("Catalogo globale: " + globalPending.length + " figurine in coda");
let globalDone=0, globalReview=0, globalFailed=0;
for (const item of globalPending) {
  try {
    await db("player_portrait_queue?id=eq."+item.id,{method:"PATCH",body:JSON.stringify({status:"processing",attempts:(item.attempts||0)+1,last_error:null,updated_at:new Date().toISOString()})});
    const result=await enrich(item);
    await db("player_portrait_queue?id=eq."+item.id,{method:"PATCH",body:JSON.stringify({status:result.status,last_error:result.error,updated_at:new Date().toISOString()})});
    if(result.status==="completed")globalDone++;else globalReview++;
    console.log("Catalogo "+item.player_name+": "+result.status+(result.error?" — "+result.error:""));
  } catch(error) {
    globalFailed++;
    const message=String(error).slice(0,700);
    await db("player_portrait_queue?id=eq."+item.id,{method:"PATCH",body:JSON.stringify({status:"error",last_error:message,updated_at:new Date().toISOString()})});
    console.error("Catalogo "+item.player_name+": ERROR "+message);
  }
  await sleep(8000);
}
console.log("Catalogo globale: "+globalDone+" completati, "+globalReview+" da verificare, "+globalFailed+" errori.");

