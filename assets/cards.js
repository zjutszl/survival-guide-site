(()=>{'use strict';
const G=globalThis,K_SCHED='ark:schedules',K_PREFS='ark:prefs',DAY_MS=864e5,MAX_DAYS=365,DEF_SIZE=10,MIN_SIZE=5,MAX_SIZE=50,UNDO_CAP=20;
const BAD_KEYS=new Set(['__proto__','constructor','prototype']),SAFE_SLUG=/^[a-z0-9-]+$/i,own=Object.hasOwn;
const UI_DEF={mastered:'Mastered',reviewable:'Review',unseen:'New',startSession:'Start round',startPractice:'Practice round (no reschedule)',anotherRound:'Another round',practiceBadge:'Practice · schedule unchanged',undone:'Undone',sessionDone:'Round complete',allMastered:'All cards mastered in this deck',nextHint:'Next check in about',emptyDeck:'No cards in this deck yet.',browseGuide:'Browse guide',relearnLabel:'This round',sourceLabel:'Source article',singleDeck:'Article cards',saved:'Saved',resetDone:'Progress reset.',allLabel:'All decks',bookmarkedLabel:'Bookmarked',urgency1:'Critical',urgency2:'High',urgency3:'Sustained',unitDay:'d',unitWeek:'w',unitMonth:'mo',unitYear:'y'};
const ERR_Q='Storage full — not saved.',ERR_S='Storage unavailable.';
const isS=x=>typeof x==='string',isN=x=>typeof x==='number'&&Number.isFinite(x),isA=Array.isArray,isObj=x=>!!x&&typeof x==='object'&&!isA(x);
const r2=n=>Math.round(n*100)/100,isQ=e=>e?.code===22||/quota/i.test(e?.name);
const clamp=(n,lo,hi,fb)=>isN(Number(n))?Math.min(hi,Math.max(lo,Math.round(Number(n)))):fb;
const tr=(fn,fb)=>{try{return fn()}catch{return fb}};
const asc=(a,b)=>(a<b?-1:a>b?1:0),byUrg=(a,b)=>(a[0].urgency||3)-(b[0].urgency||3)||a[1]-b[1]||asc(a[0].id,b[0].id);
const mkS=(state,reps,intervalDays,ease,lapses,due,updatedAt)=>({state,reps,intervalDays,ease,lapses,due,updatedAt});
const getApp=()=>G.__ARK_APP__||null;
const isSafeId=id=>isS(id)&&id.length>0&&id.length<=128&&!BAD_KEYS.has(id)&&!/[\0\\]/.test(id);
const isSafeSlug=sl=>isS(sl)&&sl.length>0&&sl.length<=120&&!BAD_KEYS.has(sl)&&SAFE_SLUG.test(sl);
const isTag=(el,re)=>re.test(el?.tagName||'');
const setH=(el,h)=>{if(el)el.hidden=h};
const setFb=(el,fb)=>{if(!el)return;if(fb){el.setAttribute('lang','en');el.setAttribute('dir','ltr')}else{el.removeAttribute('lang');el.removeAttribute('dir')}};
const tc=(el,v)=>{if(el)el.textContent=String(v??'')};
const on=(el,ev,fn)=>el?.addEventListener?.(ev,fn);

function safeStorage(st){
  if(typeof st?.available==='boolean')return st;
  const app=getApp(),raw=arguments.length?st:tr(()=>G.localStorage);
  let w;
  if(app?.safeStorage)w=app.safeStorage(raw);
  else{
    let ok=false;
    if(raw?.getItem&&raw.setItem&&raw.removeItem){
      try{raw.setItem('ark_p','1');raw.removeItem('ark_p');ok=true}
      catch(e){ok=!!(isQ(e)&&tr(()=>(raw.getItem('ark_p'),true),false))}
    }
    w={available:ok,getItem:k=>tr(()=>raw.getItem(k),null),setItem:(k,v)=>{try{raw.setItem(k,v);return true}catch(e){if(!isQ(e))w.available=false;return false}}};
  }
  w.removeItem=k=>{try{raw.removeItem(k);return true}catch(e){if(!isQ(e))w.available=false;return false}};
  return w;
}

function stripKeys(v,d=0){
  if(d>8)throw new Error('Payload too deep');
  if(isA(v))return v.map(x=>stripKeys(x,d+1));
  if(!isObj(v))return v;
  const o=Object.create(null);
  for(const k of Object.keys(v))if(!BAD_KEYS.has(k))o[k]=stripKeys(v[k],d+1);
  return o;
}
const parseJson=t=>stripKeys(JSON.parse(t,(k,v)=>BAD_KEYS.has(k)?undefined:v));
const copyMap=m=>{const o=Object.create(null);if(isObj(m))for(const id of Object.keys(m))if(isSafeId(id)&&isObj(m[id]))o[id]={...m[id]};return o};

function normFields(raw,state,due,fbL){
  const ease=isN(raw.ease)?Math.max(1.3,r2(raw.ease)):2.5;
  const lapses=Number.isInteger(raw.lapses)&&raw.lapses>=0?raw.lapses:fbL;
  const updatedAt=isN(raw.updatedAt)?raw.updatedAt:0;
  return state==='review'
    ?mkS('review',Number.isInteger(raw.reps)&&raw.reps>=1?raw.reps:1,isN(raw.intervalDays)&&raw.intervalDays>=1?raw.intervalDays:1,ease,lapses,due,updatedAt)
    :mkS('relearn',0,0,ease,lapses,due,updatedAt);
}

function normalizeSchedule(raw){
  if(!isObj(raw)||!isN(raw.due))return null;
  const explicit=raw.state==='review'||raw.state==='relearn';
  const st=explicit?raw.state:(Number.isInteger(raw.reps)&&raw.reps>0&&isN(raw.intervalDays)&&raw.intervalDays>0?'review':'relearn');
  return normFields(raw,st,raw.due,!explicit&&st==='relearn'?1:0);
}

function loadSchedules(store){
  const s=safeStorage(store),m=Object.create(null),raw=s.available?tr(()=>parseJson(s.getItem(K_SCHED)||'{}'),null):null;
  if(isObj(raw))for(const id of Object.keys(raw))if(isSafeId(id)){const n=normalizeSchedule(raw[id]);if(n)m[id]=n}
  return m;
}
const saveSchedules=(store,m)=>{const s=safeStorage(store);return!!(s.available&&isObj(m)&&s.setItem(K_SCHED,JSON.stringify(copyMap(m))))};

function loadPrefs(store){
  const s=safeStorage(store),raw=s.available?tr(()=>parseJson(s.getItem(K_PREFS)||'{}'),null):null,n=isObj(raw)?raw.sessionSize:null;
  return{sessionSize:Number.isInteger(n)&&n>=MIN_SIZE&&n<=MAX_SIZE?n:DEF_SIZE};
}
const savePrefs=(store,p)=>{const s=safeStorage(store),v=p?.sessionSize,t=isS(v)?v.trim():v;return!!(s.available&&s.setItem(K_PREFS,JSON.stringify({sessionSize:t===''?DEF_SIZE:clamp(t,MIN_SIZE,MAX_SIZE,DEF_SIZE)})))};

function gradeCard(prev,rating,nowMs=Date.now()){
  const r=Number(rating);
  if(r!==1&&r!==2&&r!==3&&r!==4)throw new RangeError(`Invalid rating: ${rating}`);
  const now=isN(nowMs)?nowMs:Date.now();
  const cur=!isObj(prev)?'new':normalizeSchedule(prev)||(prev.state==='review'||prev.state==='relearn'?normFields(prev,prev.state,isN(prev.due)?prev.due:now,0):'new');
  if(cur==='new'){
    if(r===1)return mkS('relearn',0,0,2.5,0,now,now);
    const d=r===2?3:r===3?7:21;
    return mkS('review',1,d,r===2?2.35:r===3?2.5:2.65,0,now+d*DAY_MS,now);
  }
  if(cur.state==='relearn'){
    if(r===1)return mkS('relearn',0,0,cur.ease,cur.lapses,now,now);
    const d=r===2?3:r===3?5:14,e=r===2?Math.max(1.3,r2(cur.ease-0.1)):r===3?cur.ease:r2(cur.ease+0.15);
    return mkS('review',1,d,e,cur.lapses,now+d*DAY_MS,now);
  }
  if(r===1)return mkS('relearn',0,0,Math.max(1.3,r2(cur.ease-0.2)),cur.lapses+1,now,now);
  const base=Math.max(1,cur.intervalDays),over=Math.max(0,(now-cur.due)/DAY_MS);
  const hard=Math.min(MAX_DAYS,Math.max(base+1,Math.round((base+over/4)*1.2)));
  const good=Math.min(MAX_DAYS,Math.max(hard+1,Math.round((base+over/2)*cur.ease)));
  const eEase=r2(cur.ease+0.15),easy=Math.min(MAX_DAYS,Math.max(good+1,Math.round((base+over)*eEase*1.3)));
  if(r===2)return mkS('review',Math.max(1,cur.reps),hard,Math.max(1.3,r2(cur.ease-0.15)),cur.lapses,now+hard*DAY_MS,now);
  if(r===3)return mkS('review',cur.reps+1,good,cur.ease,cur.lapses,now+good*DAY_MS,now);
  return mkS('review',cur.reps+1,easy,eEase,cur.lapses,now+easy*DAY_MS,now);
}

const unit=(u,k,a,fb)=>isS(u?.[k])?u[k]:isS(u?.[a])?u[a]:fb;
function formatIntervalDays(days,u={}){
  const d=Math.max(1,Math.round(isN(days)?days:1));
  if(d>=MAX_DAYS)return Math.round(d/MAX_DAYS)+unit(u,'unitYear','y','y');
  if(d>=30)return Math.max(1,Math.round(d/30))+unit(u,'unitMonth','mo','mo');
  if(d%7===0)return d/7+unit(u,'unitWeek','w','w');
  return d+unit(u,'unitDay','d','d');
}
const previewIntervals=(prev,nowMs=Date.now(),l={})=>({1:unit(l,'relearnLabel','again','This round'),2:formatIntervalDays(gradeCard(prev,2,nowMs).intervalDays,l),3:formatIntervalDays(gradeCard(prev,3,nowMs).intervalDays,l),4:formatIntervalDays(gradeCard(prev,4,nowMs).intervalDays,l)});

function filterOfficialCards(cards,filter={}){
  if(!isA(cards))return[];
  const f=isObj(filter)?filter:{},slug=isS(f.slug)&&f.slug?f.slug:'';
  if(slug&&!isSafeSlug(slug))return[];
  const bm=isA(f.bookmarkedSlugs)||f.deck==='bookmarked'?new Set(isA(f.bookmarkedSlugs)?f.bookmarkedSlugs:[]):null;
  const fd=isS(f.folder)&&f.folder?f.folder:'',dm=isS(f.domain)&&f.domain?f.domain:'';
  return cards.filter(c=>c&&isSafeId(c.id)&&(!slug||c.slug===slug)&&(!bm||bm.has(c.slug))&&(!fd||(isA(c.scenarios)&&c.scenarios.includes(fd)))&&(!dm||c.domain===dm));
}
const getSched=(m,id)=>own(m,id)?normalizeSchedule(m[id]):null;

function summarizeDeck(cards,schedules,nowMs=Date.now()){
  const now=isN(nowMs)?nowMs:Date.now(),m=isObj(schedules)?schedules:Object.create(null);
  let total=0,mastered=0,dueCount=0,unseenCount=0,nextDueMs=null;
  for(const c of isA(cards)?cards:[]){
    if(!c||!isSafeId(c.id))continue;
    total++;
    const s=getSched(m,c.id);
    if(!s)unseenCount++;
    else if(s.state==='relearn'||s.due<=now)dueCount++;
    else{mastered++;if(nextDueMs===null||s.due<nextDueMs)nextDueMs=s.due}
  }
  return{total,mastered,dueCount,unseenCount,nextDueMs};
}

function buildSession(cards,schedules,filter={},opts={},nowMs=Date.now()){
  const now=isN(nowMs)?nowMs:Date.now(),f=isObj(filter)?filter:{},deck=filterOfficialCards(cards,f);
  const m=isObj(schedules)?schedules:Object.create(null),stats=summarizeDeck(deck,m,now);
  const rs=Number(opts?.sessionSize),sz=isN(rs)&&rs>=1?Math.min(MAX_SIZE,Math.round(rs)):DEF_SIZE;
  const limit=isS(f.slug)&&f.slug?deck.length:sz,prac=!!opts?.practice;
  let queue;
  if(prac)queue=deck.map(c=>[c,getSched(m,c.id)?.due??Number.MAX_SAFE_INTEGER]).sort(byUrg).slice(0,limit).map(x=>x[0]);
  else{
    const rel=[],due=[],neu=[];
    for(const c of deck){
      const s=getSched(m,c.id);
      if(!s)neu.push(c);
      else if(s.state==='relearn')rel.push([c,s.updatedAt]);
      else if(s.due<=now)due.push([c,s.due]);
    }
    rel.sort(byUrg);due.sort(byUrg);
    neu.sort((a,b)=>(a.urgency||3)-(b.urgency||3)||asc(a.id,b.id));
    queue=[...rel.map(x=>x[0]),...due.map(x=>x[0]),...neu].slice(0,limit);
  }
  return{mode:prac?'practice':'study',queue,sessionTotal:queue.length,passedCount:0,stats};
}

function applySessionRating(session,schedules,rating,nowMs=Date.now()){
  const r=Number(rating);
  if(r!==1&&r!==2&&r!==3&&r!==4)throw new RangeError(`Invalid rating: ${rating}`);
  if(!session||!isA(session.queue)||!session.queue.length)return{nextSession:session,nextSchedules:schedules,undoEntry:null};
  const now=isN(nowMs)?nowMs:Date.now(),prevQueue=session.queue.slice();
  const prevPassedCount=Number.isInteger(session.passedCount)?session.passedCount:0,[cur,...rest]=prevQueue;
  const m=isObj(schedules)?schedules:Object.create(null),prevSchedule=own(m,cur.id)?{...m[cur.id]}:undefined;
  const nextSchedules=session.mode==='practice'?schedules:Object.assign(copyMap(m),{[cur.id]:gradeCard(prevSchedule,r,now)});
  if(r===1)rest.splice(Math.min(3,rest.length),0,cur);
  return{nextSession:{...session,queue:rest,passedCount:r===1?prevPassedCount:prevPassedCount+1},nextSchedules,undoEntry:{cardId:cur.id,prevSchedule,prevQueue,prevPassedCount}};
}

function restoreUndo(session,schedules,e){
  if(!e||!isSafeId(e.cardId))return{nextSession:session,nextSchedules:schedules};
  let nextSchedules=schedules;
  if(session?.mode!=='practice'){
    nextSchedules=copyMap(schedules);
    if(e.prevSchedule===undefined)delete nextSchedules[e.cardId];
    else nextSchedules[e.cardId]={...e.prevSchedule};
  }
  return{nextSession:{...session,queue:isA(e.prevQueue)?e.prevQueue.slice():[],passedCount:Number.isInteger(e.prevPassedCount)?e.prevPassedCount:0},nextSchedules};
}

function routeFromKey(key){
  if(key==='all')return{view:'study',deckKey:'all',filter:{}};
  if(key==='bookmarked')return{view:'study',deckKey:'bookmarked',filter:{deck:'bookmarked'}};
  const i=isS(key)?key.indexOf(':'):-1,k=i>0?key.slice(0,i):'',id=i>0?key.slice(i+1):'';
  return isSafeSlug(id)&&(k==='folder'||k==='domain'||k==='slug')?{view:'study',deckKey:key,filter:{[k]:id}}:{view:'overview'};
}

function parseHashRoute(hash){
  if(!isS(hash))return{view:'overview'};
  const raw=hash[0]==='#'?hash.slice(1):hash,eq=raw.indexOf('=');
  if(!raw||raw==='overview'||eq<=0||raw.includes('&'))return{view:'overview'};
  const k=raw.slice(0,eq),v=tr(()=>decodeURIComponent(raw.slice(eq+1)),'');
  if(!isSafeSlug(v))return{view:'overview'};
  if(k==='deck')return v==='all'||v==='bookmarked'?routeFromKey(v):{view:'overview'};
  return k==='folder'||k==='domain'||k==='slug'?routeFromKey(k+':'+v):{view:'overview'};
}

const hashFor=r=>r?.view!=='study'?'':r.deckKey==='all'||r.deckKey==='bookmarked'?'#deck='+r.deckKey:'#'+r.deckKey.replace(':','=');
const isOpen=el=>!!(el&&(el.open||el.hasAttribute?.('open')));
const mk=(d,tag,attrs,txt)=>{const el=d.createElement(tag);if(attrs)for(const k of Object.keys(attrs))el.setAttribute(k,attrs[k]);if(txt!==undefined)tc(el,txt);return el};
const isInput=el=>{const a=getApp();if(a?.isInputTarget)return a.isInputTarget(el);const c=el?.getAttribute?.('contenteditable');return!!(el&&(isTag(el,/^(INPUT|TEXTAREA|SELECT)$/i)||el.isContentEditable||(isS(c)&&/^(|true|plaintext-only)$/i.test(c))))};

async function initCards(opts={}){
  const{doc=G.document,win=G}=opts,$=id=>doc?.getElementById?.(id);
  if(!doc?.body||!doc?.documentElement||!$('cards-app'))return{storageAvailable:false};
  const st=safeStorage('storage'in opts?opts.storage:tr(()=>G.localStorage));
  const ff='fetchFn'in opts?opts.fetchFn:G.fetch,nowFn=typeof opts.nowFn==='function'?opts.nowFn:()=>Date.now();
  doc.documentElement.classList.add('js');
  if(doc.documentElement.dataset)doc.documentElement.dataset.storage=st.available?'1':'0';

  const warn=$('cards-storage-warn'),ovEl=$('cards-overview'),ovSum=$('ov-summary'),ovProg=$('ov-progress'),ovStart=$('ov-start-btn');
  const sizeIn=$('session-size'),setStat=$('settings-status'),resetBtn=$('reset-progress-btn');
  const inlBox=$('reset-inline-confirm'),inlNo=$('reset-inline-no'),inlYes=$('reset-inline-yes'),resetDlg=$('reset-confirm-dialog');
  const stEl=$('cards-study'),backBtn=$('study-back-btn'),deckEl=$('study-deck-name'),pracBadge=$('study-practice-badge');
  const countEl=$('study-count'),undoBtn=$('study-undo-btn'),stProg=$('study-progress'),stage=$('card-stage');
  const meta=$('card-meta'),qEl=$('card-question'),aEl=$('card-answer'),flipBtn=$('card-flip-btn');
  const ratings=$('card-ratings'),emptyEl=$('card-empty'),stStat=$('study-status');
  const rateBtns=ratings?.querySelectorAll?[...ratings.querySelectorAll('button[data-rate]')]:[];
  const deckRows=doc.querySelectorAll?[...doc.querySelectorAll('[data-deck-key]')]:[];
  const deckNames=Object.create(null);
  for(const row of deckRows){const k=row.getAttribute('data-deck-key'),t=row.querySelector?.('span')?.textContent;if(k&&t)deckNames[k]=t}
  if(!st.available){setH(warn,false);if(sizeIn)sizeIn.disabled=true;if(resetBtn)resetBtn.disabled=true}

  let schedules=loadSchedules(st);
  const prefs=loadPrefs(st);
  if(sizeIn)sizeIn.value=String(prefs.sessionSize);
  const url=doc.body.getAttribute?.('data-cards-url')||'cards.json';
  const data=typeof ff==='function'?await tr(async()=>{const r=await ff(url);return r?.ok?r.json():null},null):null;
  const ui=Object.create(null);
  for(const k of Object.keys(UI_DEF)){const v=isObj(data?.ui)&&own(data.ui,k)?data.ui[k]:null;ui[k]=isS(v)&&v?v:UI_DEF[k]}
  const titles=Object.create(null);
  if(isObj(data?.titles))for(const sl of Object.keys(data.titles))if(isSafeSlug(sl)&&isS(data.titles[sl]))titles[sl]=data.titles[sl];
  const official=isA(data?.cards)?data.cards.filter(c=>isObj(c)&&isSafeId(c.id)&&isS(c.q)&&isS(c.a)):[];

  const app=getApp(),inst=app?.instance||null;
  const getBm=()=>inst?.getBookmarks?.()??app?.getBookmarks?.(st)??[];
  const anyDlg=()=>isOpen(resetDlg)||isOpen($('kbd-help'));
  const flt=r=>r.deckKey==='bookmarked'?{...r.filter,bookmarkedSlugs:getBm()}:r.filter;
  const nameOf=r=>{
    if(r.deckKey?.startsWith('slug:')){const sl=r.deckKey.slice(5);return own(titles,sl)?titles[sl]:ui.singleDeck}
    return r.deckKey&&own(deckNames,r.deckKey)?deckNames[r.deckKey]:r.deckKey==='bookmarked'?ui.bookmarkedLabel:ui.allLabel;
  };
  const hasDecks=Object.keys(deckNames).length>0;
  const setProg=(el,v,m)=>{if(el){el.max=Math.max(1,m);el.value=Math.min(el.max,Math.max(0,v))}};
  const setUndo=en=>{if(undoBtn){undoBtn.disabled=!en;en?undoBtn.removeAttribute('aria-disabled'):undoBtn.setAttribute('aria-disabled','true')}};
  const unavailMsg=()=>warn?.textContent||ERR_S;
  const isUnknownDeck=r=>(r.filter?.folder||r.filter?.domain)&&hasDecks&&!own(deckNames,r.deckKey)&&!filterOfficialCards(official,flt(r)).length;
  const counts=s=>`${s.mastered}/${s.total} · ${ui.reviewable} ${s.dueCount} · ${ui.unseen} ${s.unseenCount}`;

  let view='overview',route={view:'overview'},session=null,revealed=false,undoStack=[],expHash=null,lastRow=null,inlTxt=null;
  function degradeStorage(target){
    if(doc.documentElement.dataset)doc.documentElement.dataset.storage='0';
    setH(warn,false);if(sizeIn)sizeIn.disabled=true;if(resetBtn)resetBtn.disabled=true;
    if(session){session.mode='practice';setH(pracBadge,false)}
    tc(target,unavailMsg());
  }
  const setHash=h=>{if(!win?.location||(win.location.hash||'')===h)return;expHash=h;tr(()=>{win.location.hash=h})};
  const persist=next=>saveSchedules(st,next)?true:(st.available?tc(stStat,ERR_Q):degradeStorage(stStat),false);

  function renderOv(){
    const now=nowFn(),s=summarizeDeck(official,schedules,now),p=s.dueCount+s.unseenCount;
    tc(ovSum,`${ui.mastered} ${counts(s)}`);
    setProg(ovProg,s.mastered,s.total);
    if(ovStart){ovStart.disabled=!s.total;tc(ovStart,p?`${ui.startSession} (${Math.min(prefs.sessionSize,p)})`:s.total?ui.startPractice:ui.startSession)}
    for(const row of deckRows){
      const r=routeFromKey(row.getAttribute('data-deck-key'));
      if(r.view==='study')tc(row.querySelector?.('.fc-counts'),counts(summarizeDeck(filterOfficialCards(official,flt(r)),schedules,now)));
    }
  }

  function renderEmpty(now){
    if(!emptyEl)return;
    emptyEl.textContent='';
    const ds=summarizeDeck(filterOfficialCards(official,flt(route)),schedules,now);
    if(!ds.total){emptyEl.appendChild(mk(doc,'p',null,ui.emptyDeck));emptyEl.appendChild(mk(doc,'a',{href:'index.html'},ui.browseGuide));return}
    const allDone=ds.dueCount+ds.unseenCount===0,more=!allDone&&session.mode!=='practice';
    if(allDone){
      emptyEl.appendChild(mk(doc,'p',null,session.sessionTotal?`${ui.sessionDone} · ${ui.allMastered}`:ui.allMastered));
      if(isN(ds.nextDueMs))emptyEl.appendChild(mk(doc,'p',{class:'tag'},`${ui.nextHint} ${formatIntervalDays(Math.max(1,Math.ceil((ds.nextDueMs-now)/DAY_MS)),ui)}`));
    }else emptyEl.appendChild(mk(doc,'p',null,`${ui.sessionDone} (${session.passedCount}/${session.sessionTotal})`));
    const b=mk(doc,'button',{type:'button'},more?ui.anotherRound:ui.startPractice);
    on(b,'click',()=>enter(route,!more,false));
    emptyEl.appendChild(b);
  }

  function renderStudy(){
    if(!session)return;
    const now=nowFn();
    tc(deckEl,nameOf(route));
    const slugCards=route.deckKey?.startsWith('slug:')?filterOfficialCards(official,flt(route)):null;
    setFb(deckEl,!!(slugCards?.length&&slugCards.every(x=>x.isFallback===true)));
    setH(pracBadge,session.mode!=='practice');
    tc(countEl,`${session.passedCount}/${session.sessionTotal}`);
    setProg(stProg,session.passedCount,session.sessionTotal);setUndo(undoStack.length>0);
    if(!session.queue.length){setH(stage,true);setH(emptyEl,false);return renderEmpty(now)}
    const c=session.queue[0];
    if(stage){stage.hidden=false;stage.classList[c.urgency===1?'add':'remove']('fc-urg-1')}
    setH(emptyEl,true);
    if(meta){
      meta.textContent='';
      meta.appendChild(mk(doc,'span',null,ui['urgency'+c.urgency]||String(c.urgency||'')));
      if(isSafeSlug(c.slug)){meta.appendChild(mk(doc,'span',null,' · '));meta.appendChild(mk(doc,'a',{href:`a/${c.slug}.html`},ui.sourceLabel))}
    }
    tc(qEl,c.q);tc(aEl,c.a);setFb(qEl,!!c.isFallback);setFb(aEl,!!c.isFallback);setH(aEl,!revealed);setH(flipBtn,revealed);setH(ratings,!revealed);
    const pv=previewIntervals(own(schedules,c.id)?schedules[c.id]:undefined,now,ui);
    for(const b of rateBtns)tc(b.querySelector?.('.rate-next'),pv[Number(b.getAttribute('data-rate'))]||'');
  }

  function enter(nr,prac,push){
    if(isUnknownDeck(nr))return view==='study'?goOv(false):undefined;
    view='study';route=nr;revealed=false;undoStack=[];
    session=buildSession(official,schedules,flt(nr),{sessionSize:prefs.sessionSize,practice:!!(prac||!st.available)},nowFn());
    setH(ovEl,true);setH(stEl,false);tc(stStat,'');
    if(push)setHash(hashFor(nr));
    renderStudy();(session.queue.length?flipBtn:backBtn)?.focus?.();
  }
  function goOv(push){
    view='overview';route={view:'overview'};session=null;revealed=false;undoStack=[];
    setH(stEl,true);setH(ovEl,false);tc(stStat,'');
    if(push)setHash('');
    renderOv();(lastRow||ovStart)?.focus?.();
  }
  const startDef=()=>{const s=summarizeDeck(official,schedules,nowFn());if(!s.total)return false;lastRow=ovStart;enter({view:'study',deckKey:'all',filter:{}},!(s.dueCount+s.unseenCount),true);return true};
  const flip=()=>{if(view==='study'&&!revealed&&session?.queue?.length){revealed=true;renderStudy();if(aEl){aEl.setAttribute('tabindex','-1');aEl.focus?.()}}};
  const grade=r=>{
    if(view!=='study'||!revealed||!session?.queue?.length||anyDlg())return false;
    const res=applySessionRating(session,schedules,r,nowFn());
    if(session.mode!=='practice'&&st.available&&!persist(res.nextSchedules))return true;
    session=res.nextSession;schedules=res.nextSchedules;
    if(res.undoEntry&&undoStack.push(res.undoEntry)>UNDO_CAP)undoStack.shift();
    revealed=false;tc(stStat,'');renderStudy();
    (session.queue.length?flipBtn:emptyEl?.querySelector?.('button')||emptyEl?.querySelector?.('a')||backBtn)?.focus?.();
    return true;
  };
  const undo=()=>{
    if(view!=='study'||!undoStack.length||anyDlg())return;
    const e=undoStack.pop(),res=restoreUndo(session,schedules,e);
    if(session.mode!=='practice'&&st.available&&!persist(res.nextSchedules))return undoStack.push(e);
    session=res.nextSession;schedules=res.nextSchedules;revealed=false;
    renderStudy();tc(stStat,ui.undone);flipBtn?.focus?.();
  };
  const hideInl=()=>inlBox&&!inlBox.hidden?(inlBox.hidden=true,resetBtn?.focus?.(),true):false;
  const doReset=()=>{if(st.available){if(!st.removeItem(K_SCHED))return st.available?tc(setStat,ERR_Q):degradeStorage(setStat);schedules=Object.create(null);undoStack=[];tc(setStat,ui.resetDone);renderOv()}};
  const closeReset=()=>{if(!isOpen(resetDlg))return false;resetDlg.returnValue='';resetDlg.close?resetDlg.close():resetDlg.removeAttribute('open');resetBtn?.focus?.();return true};

  on(ovStart,'click',startDef);
  for(const row of deckRows)on(row,'click',ev=>{
    if(ev?.ctrlKey||ev?.metaKey||ev?.shiftKey||ev?.altKey)return;
    const r=routeFromKey(row.getAttribute('data-deck-key'));
    if(r.view==='study'){ev?.preventDefault?.();lastRow=row;enter(r,false,true)}
  });
  on(backBtn,'click',()=>goOv(true));
  on(flipBtn,'click',ev=>{ev?.stopPropagation?.();flip()});
  on(stage,'click',ev=>{
    if(view!=='study'||revealed||!session?.queue?.length)return;
    for(let n=ev?.target;n&&n!==stage;n=n.parentNode)if(isTag(n,/^(A|BUTTON)$/i))return;
    const sel=tr(()=>win?.getSelection?.(),null);
    if(sel&&String(sel.toString?sel.toString():sel).length>0)return;
    flip();
  });
  for(const b of rateBtns)on(b,'click',()=>grade(Number(b.getAttribute('data-rate'))));
  on(undoBtn,'click',undo);
  on(sizeIn,'change',()=>{
    if(!st.available)return;
    const raw=String(sizeIn.value??'').trim();
    const n=!raw?prefs.sessionSize:clamp(raw,MIN_SIZE,MAX_SIZE,prefs.sessionSize);
    sizeIn.value=String(n);
    if(savePrefs(st,{sessionSize:n})){prefs.sessionSize=n;tc(setStat,ui.saved);renderOv()}
    else st.available?tc(setStat,ERR_Q):degradeStorage(setStat);
  });
  on(resetBtn,'click',()=>{
    if(!st.available)return;
    if(typeof resetDlg?.showModal==='function'){resetDlg.returnValue='';if(!resetDlg.open)resetDlg.showModal()}
    else if(inlBox){
      if(!inlTxt){const t=resetDlg?.querySelector?.('p')?.textContent;if(t){inlTxt=mk(doc,'p',null,t);inlBox.insertBefore?inlBox.insertBefore(inlTxt,inlBox.firstChild||null):inlBox.appendChild(inlTxt)}}
      inlBox.hidden=false;inlNo?.focus?.();
    }
  });
  on(resetDlg,'cancel',()=>{resetDlg.returnValue=''});
  on(resetDlg,'close',()=>{const v=resetDlg.returnValue;resetDlg.returnValue='';if(v==='confirm')doReset();resetBtn?.focus?.()});
  on(inlNo,'click',hideInl);
  on(inlYes,'click',()=>{hideInl();doReset()});
  on(win,'hashchange',()=>{
    const h=win?.location?.hash||'';
    if(expHash!==null&&h===expHash){expHash=null;return}
    expHash=null;
    const r=parseHashRoute(h);
    r.view==='study'?enter(r,false,false):goOv(false);
  });
  on(doc,'keydown',ev=>{
    if(!ev||ev.defaultPrevented||ev.ctrlKey||ev.metaKey||ev.altKey||isInput(ev.target)||anyDlg()||view!=='study')return;
    if(ev.key==='z'||ev.key==='Z'){if(undoStack.length){ev.preventDefault?.();undo()}}
    else if(ev.key===' '&&!isTag(ev.target,/^(A|BUTTON|SUMMARY)$/i)&&!revealed&&session?.queue?.length){ev.preventDefault?.();flip()}
  });

  if(inst){
    inst.onEnter=()=>{
      if(anyDlg())return false;
      if(view==='overview'){if(isTag(doc.activeElement,/^(A|BUTTON|SUMMARY|INPUT|TEXTAREA|SELECT)$/i))return false;return startDef()}
      if(view==='study'&&!revealed&&session?.queue?.length){flip();return true}
      return false;
    };
    inst.onRate=grade;
    inst.onEscape=()=>closeReset()||hideInl()||(view==='study'?(goOv(true),true):false);
  }

  renderOv();
  const initR=parseHashRoute(win?.location?.hash||'');
  if(initR.view==='study')enter(initR,false,false);
  return{storageAvailable:st.available};
}

G.__ARK_CARDS__={normalizeSchedule,loadSchedules,saveSchedules,loadPrefs,savePrefs,gradeCard,formatIntervalDays,previewIntervals,filterOfficialCards,summarizeDeck,buildSession,applySessionRating,restoreUndo,parseHashRoute,initCards};
if(!G.__ARK_NO_AUTO_INIT__&&G.document&&G.window)G.document.readyState==='loading'?G.document.addEventListener('DOMContentLoaded',()=>initCards()):initCards();
})();
