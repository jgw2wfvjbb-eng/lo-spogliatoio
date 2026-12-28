// Lo Spogliatoio · official Serie A catalog sync via Lega Serie A public SDP API.
// Names, teams and roles are sourced from the official Lega Serie A data platform.
// Player photos are processed separately and only when a reusable license is confirmed.
const base=process.env.SUPABASE_URL?.replace(/\/$/,"");
const key=process.env.SUPABASE_SERVICE_ROLE_KEY;
if(!base||!key)throw new Error("Missing SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY");
const dbHeaders={apikey:key,Authorization:"Bearer "+key,"Content-Type":"application/json",Prefer:"return=representation"};
const API="https://api-sdp.legaseriea.it/v1/serie-a/football";
const COMP="serie-a::Football_Competition::ec93b94f74294dc98ab5bcfd67fc0d88";
const SEASON="2026/2027";
const roleMap={1:"P",2:"D",3:"C",4:"A"};
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
const enc=s=>encodeURIComponent(s);
async function getApi(path){
 let last;
 for(let n=0;n<4;n++){
  try{
   const res=await fetch(API+path,{headers:{"User-Agent":"Mozilla/5.0 LoSpogliatoio catalog sync","Accept":"application/json"}});
   if(!res.ok)throw new Error("Lega API HTTP "+res.status+" "+path);
   return await res.json();
  }catch(e){last=e;if(n<3)await sleep(600*(n+1))}
 }
 throw last;
}
async function db(path,options={}){
 const res=await fetch(base+"/rest/v1/"+path,{...options,headers:{...dbHeaders,...(options.headers||{})}});
 const body=await res.text();if(!res.ok)throw new Error("Supabase "+res.status+": "+body.slice(0,700));
 return body?JSON.parse(body):[];
}
const clean=s=>String(s||"").normalize("NFD").replace(/[\u0300-\u036f]/g,"").toLowerCase().replace(/[^a-z0-9 ]/g," ").replace(/\s+/g," ").trim();
const playerName=p=>p.displayName||[p.mediaFirstName,p.mediaLastName].filter(Boolean).join(" ").trim()||p.shortName||p.shirtName||"";
async function main(){
 const seasonData=await getApi("/competitions/"+enc(COMP)+"/seasons?locale=en-GB");
 const season=(seasonData.seasons||[]).find(s=>s.seasonName===SEASON||s.seasonName==="2026/27");
 if(!season)throw new Error("Lega Serie A non restituisce la stagione "+SEASON);
 const seasonId=season.seasonId;
 const standingData=await getApi("/seasons/"+enc(seasonId)+"/standings/overall?locale=en-GB");
 const teams=standingData.standings?.[0]?.teams||[];
 if(teams.length!==20)throw new Error("Attese 20 squadre ufficiali, ricevute "+teams.length+". Nessun dato scritto.");
 const teamById=new Map();
 for(const t of teams){
  const name=t.mediaName||t.officialName||t.shortName;
  if(!name||!t.teamId)continue;
  teamById.set(t.teamId,name);
 }
 const raw=[];
 for(let page=1;page<=40;page++){
  const d=await getApi("/seasons/"+enc(seasonId)+"/stats/players?category=General&page="+page+"&locale=en-GB");
  const list=d.players||[];
  raw.push(...list);
  console.log("Pagina "+page+": "+list.length+" calciatori");
  if(!d.pagination||d.pagination.isLastPage||page>=(d.pagination.totalPages||1))break;
  await sleep(120);
 }
 const unique=new Map();
 for(const p of raw){
  const teamId=p.team?.teamId,club=teamById.get(teamId),role=roleMap[p.role],name=playerName(p),externalId=p.playerId||p.providerId;
  if(!club||!role||!name||!externalId)continue;
  unique.set(String(externalId),{external_id:String(externalId),name,club,role,catalog_season:"2026/27",catalog_source_url:"https://www.legaseriea.it/serie-a/statistiche/giocatori",catalog_source_license:"Lega Serie A public data platform · factual player metadata"});
 }
 const incoming=[...unique.values()];
 if(incoming.length<250)throw new Error("Solo "+incoming.length+" giocatori unici dalla fonte ufficiale; soglia minima 250. Nessun dato scritto.");
 const existing=await db("players?select=id,external_id,name,club,role&limit=10000");
 const byExternal=new Map(existing.filter(p=>p.external_id).map(p=>[String(p.external_id),p]));
 const byName=new Map();
 for(const p of existing){const k=clean(p.name);if(!byName.has(k))byName.set(k,[]);byName.get(k).push(p)}
 let inserted=0,updated=0,ambiguous=0;
 for(const p of incoming){
  let match=byExternal.get(p.external_id);
  if(!match){
   const names=byName.get(clean(p.name))||[];
   const sameClub=names.filter(x=>clean(x.club)===clean(p.club));
   if(sameClub.length===1)match=sameClub[0];
   else if(names.length===1)match=names[0];
   else if(names.length>1){ambiguous++;console.log("Ambiguo non modificato: "+p.name+" · "+p.club);continue}
  }
  if(match){
   await db("players?id=eq."+encodeURIComponent(match.id),{method:"PATCH",body:JSON.stringify(p)});
   updated++;
  }else{
   await db("players",{method:"POST",body:JSON.stringify(p)});
   inserted++;
  }
 }
 console.log(JSON.stringify({season:"2026/27",source:"Lega Serie A official SDP",clubs:teams.length,pages:raw.length,uniquePlayers:incoming.length,inserted,updated,ambiguous}));
}
main().catch(e=>{console.error(e);process.exit(1)});
