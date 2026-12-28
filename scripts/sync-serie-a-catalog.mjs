// Lo Spogliatoio · Serie A 2026/27 global squad sync
// Roster names and role lists are adapted from Wikipedia lists, republished by TacticalSnap under CC BY-SA 4.0.
// Attribution is stored per player. Portrait photos are sourced separately from Wikimedia Commons.
import * as cheerio from "cheerio";

const base=process.env.SUPABASE_URL?.replace(/\/$/,"");
const key=process.env.SUPABASE_SERVICE_ROLE_KEY;
if(!base||!key)throw new Error("Missing SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY");
const headers={apikey:key,Authorization:"Bearer "+key,"Content-Type":"application/json",Prefer:"return=representation"};
const season="2026/27";
const sourceLicense="CC BY-SA 4.0 · rosa riformattata da Wikipedia";
const clubs=[
 ["Milan","ac-milan"],["Roma","as-roma"],["Atalanta","atalanta"],["Bologna","bologna"],
 ["Cagliari","cagliari"],["Como","como"],["Fiorentina","fiorentina"],["Frosinone","frosinone"],
 ["Genoa","genoa"],["Inter","internazionale"],["Juventus","juventus"],["Lazio","lazio"],
 ["Lecce","lecce"],["Monza","monza"],["Napoli","napoli"],["Parma","parma"],
 ["Sassuolo","sassuolo"],["Torino","torino"],["Udinese","udinese"],["Venezia","venezia"]
];
const norm=s=>String(s||"").normalize("NFD").replace(/[\u0300-\u036f]/g,"").toLowerCase().replace(/[^a-z0-9 ]/g," ").replace(/\s+/g," ").trim();
const roleMap={"portieri":"P","portiere":"P","goalkeepers":"P","difensori":"D","difensore":"D","defenders":"D","centrocampisti":"C","centrocampista":"C","midfielders":"C","attaccanti":"A","attaccante":"A","forwards":"A"};
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
async function db(path,options={}){
 const res=await fetch(base+"/rest/v1/"+path,{...options,headers:{...headers,...(options.headers||{})}});
 const body=await res.text();if(!res.ok)throw new Error("Supabase "+res.status+": "+body.slice(0,600));
 return body?JSON.parse(body):[];
}
function parseSquad(html,club){
 const $=cheerio.load(html),players=[];
 $("h3").each((_,heading)=>{
  const roleText=$(heading).text().trim().toLowerCase(),role=roleMap[roleText];
  if(!role)return;
  const table=$(heading).nextAll("table").first();
  if(!table.length)return;
  table.find("tr").each((__,tr)=>{
   const cells=$(tr).find("td");
   if(cells.length<2)return;
   const name=$(cells.eq(1)).text().replace(/\s+(Capitano|in prestito)\s*/gi," ").replace(/\s+/g," ").trim();
   if(!name||/giocatore|player/i.test(name))return;
   players.push({name,club,role});
  });
 });
 // Fallback for semantic heading layouts: find each role title and the next table.
 if(!players.length){
  $("h2,h3,h4").each((_,heading)=>{
   const role=roleMap[$(heading).text().trim().toLowerCase()];if(!role)return;
   const table=$(heading).nextAll("table").first();if(!table.length)return;
   table.find("tr").each((__,tr)=>{const cells=$(tr).find("td");if(cells.length<2)return;const name=$(cells.eq(1)).text().replace(/\s+(Capitano|in prestito)\s*/gi," ").replace(/\s+/g," ").trim();if(name&&!/giocatore|player/i.test(name))players.push({name,club,role})});
  });
 }
 return players;
}
const all=[];
for(const [club,slug] of clubs){
 const url="https://tactikalsnap.com/it/clubs/serie-a/"+slug;
 const res=await fetch(url,{headers:{"User-Agent":"LoSpogliatoio/1.0 (global player catalog; contact via repository)"}});
 if(!res.ok)throw new Error("Fonte rose "+club+" HTTP "+res.status);
 const html=await res.text(),items=parseSquad(html,club);
 if(!items.length)throw new Error("Parser senza risultati per "+club+"; sincronizzazione interrotta senza scrivere dati parziali.");
 all.push(...items.map(p=>({...p,sourceUrl:url})));
 console.log(club+": "+items.length+" calciatori");
 await sleep(350);
}
const dedupe=new Map();
for(const p of all)dedupe.set(norm(p.name)+"|"+norm(p.club),p);
const incoming=[...dedupe.values()];
if(incoming.length<450)throw new Error("Solo "+incoming.length+" calciatori letti: soglia minima 450. Nessun dato scritto.");
const existing=await db("players?select=id,name,club,role&limit=10000");
const byName=new Map();
for(const p of existing){const k=norm(p.name);if(!byName.has(k))byName.set(k,[]);byName.get(k).push(p)}
let inserted=0,updated=0,ambiguous=0;
const creates=[];
for(const p of incoming){
 const matches=byName.get(norm(p.name))||[];
 const exact=matches.filter(x=>norm(x.club)===norm(p.club));
 const stamp=new Date().toISOString();
 const fields={club:p.club,role:p.role,catalog_season:season,catalog_source_url:p.sourceUrl,catalog_source_license:sourceLicense,catalog_verified_at:stamp};
 if(exact.length===1){
  const current=exact[0];
  await db("players?id=eq."+encodeURIComponent(current.id),{method:"PATCH",body:JSON.stringify(fields)});
  updated++;
 }else if(matches.length===1){
  // A unique full-name match moved clubs: preserve the player UUID and refresh club/role.
  await db("players?id=eq."+encodeURIComponent(matches[0].id),{method:"PATCH",body:JSON.stringify(fields)});
  updated++;
 }else if(matches.length>1){ambiguous++;console.log("Ambiguo, non modificato: "+p.name+" ("+p.club+")")}
 else creates.push({name:p.name,...fields});
}
for(let i=0;i<creates.length;i+=100){
 const batch=creates.slice(i,i+100);
 await db("players",{method:"POST",body:JSON.stringify(batch)});
 inserted+=batch.length;
}
console.log(JSON.stringify({season,sourceLicense,sourceCount:incoming.length,inserted,updated,ambiguous,clubs:clubs.length}));
