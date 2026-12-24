"use strict";
const $ = s => document.querySelector(s);
const all = s => Array.from(document.querySelectorAll(s));
const num = n => n.toLocaleString("en-US");
const {points, cards, checks, audio, tokens} = record;
const last = cards[cards.length-1];
const first = cards[0];
const total = audio.reduce((a,b)=>a+b, 0);
const stamps = [...new Set(points.map(t=>t.slice(5,10)))];
const byDay = stamps.map(d=>points.filter(t=>t.slice(5,10)===d));
const passes = checks.filter(c=>c==="通过").length;
const hours = Math.floor(record.minutes/60);
const duration = `${hours} 小时 ${record.minutes%60} 分`;
const shots = {
  summary:["dot-summary.png","六个项目的同一轮汇报","12 月 17 日 · 05:37"],
  day18:["dot-day18.png","七条任务的活动列表","12 月 18 日 · 多个时点"],
  paper:["dot-paper.png","从第 106 篇到第 110 篇","12 月 18 日 · 16:50"],
  report:["dot-report.png","第 93、94、95 篇的进展","12 月 17 日 · 04:53 至 08:51"],
  harzva24:["harzva-day24.jpg","Harzva 端活动页仍停在 12 月 18 日","12 月 24 日 · 10:07"],
  otis:["otis-activity.png","Otis 端活动页：两条任务已完成复核","12 月 24 日 · Otis 账号"],
  parallel:["dot-parallel-astra.jpg","双 GPT-6.2-Astra 并行独占写入","12 月 24 日 · PaperFigure + Spider"],
  astra62:["dot-astra-62.png","GPT-6.2-Astra 调通并完成 10/10 复核","12 月 24 日 · PaperFigure"],
  modelCheck:["dot-model-check.jpg","GPT-6.3-Astra 被拒时保住 2/3 断点","12 月 24 日 · PaperFigure"],
  eventDriven:["dot-event-driven.jpg","停掉 15 分钟定时轮询，改用事件触发汇报","12 月 24 日 · 11:36 Otis 端"],
  runs:["runs.png","两轮续跑的结果","09:23 与 11:23 · 日期未显示"]
};
const pic = key=>"docs/screens/"+shots[key][0];
const links = {
  timeline:"检查点时间线",tokens:"模型与 Token",handoff:"交接清单"
};
function bars(ns, from, to, label){
  return `<ul class="bars" aria-label="${label}">${ns.map((n,i)=>`<li style="height:${n/Math.max(...ns)*75}%"><span>${n}</span></li>`).join("")}</ul><div class="axis"><span>${from}</span><span>${label}</span><span>${to}</span></div>`;
}
function spark(){
  const time = r=>Date.parse(r[0]+"+08:00");
  const x = r=>600*(time(r)-time(first))/(time(last)-time(first));
  const y = r=>80-76*(r[1]-first[1])/(last[1]-first[1]);
  return `<svg class="spark" viewBox="0 0 600 84" preserveAspectRatio="none" role="img" aria-label="目录卡由 ${num(first[1])} 增加到 ${num(last[1])}"><path d="M0 84 H600" stroke="var(--wire)"/><polyline points="${cards.map(r=>x(r)+","+y(r)).join(" ")}" fill="none" stroke="var(--blue)" stroke-width="2.5" vector-effect="non-scaling-stroke" stroke-linejoin="round"/></svg><div class="axis"><span>12/17 · ${num(first[1])}</span><span>12/18 · ${num(last[1])}</span></div>`;
}
const rows = data=>data.map(([a,b])=>`<div class="part"><span>${a}</span><strong>${b}</strong></div>`).join("");
const projects = [
  {name:"AAAI 2027",sub:`${record.pairs} 篇中文稿`,value:num(record.pairs),unit:"篇中文解读",
   d:"M5 3h11l3 3v15H5z M14 3v5h5 M9 12h6 M9 16h4",pos:[191,53],
   period:"12.10 — 12.18",source:`${points.length} 个检查点，首尾相隔 ${duration}。`,
   chart:()=>bars(byDay.map(a=>a.length),"12/10","12/18","每天的检查点数"),
   text:"12 月 17 日凌晨，Dot 汇报写到第 93 篇。次日下午，清单已到第 110 篇。每篇都找到了 Markdown 和 HTML 文件，均未发布。记录跨度包含两轮之间的等待时间。",
   photo:"paper",next:"timeline"},
  {name:"PaperFigure",sub:"11 项检查通过",value:"11 / 11",unit:"项图稿检查通过",
   d:"M4 6h4v4H4z M16 3h4v4h-4z M14 16h5v5h-5z M8 8l8-3 M6 10l8 8 M18 7l-1 9",pos:[449,53],
   period:"12.17 — 12.18",source:"TIMO 图 3(b) 已重绘为可编辑 SVG。",
   chart:()=>rows([["F000605 左半图","4 条连线方向正确"],["PiFi 图 2","7 / 7 条连线正确"]]),
   text:"17 日汇报左图可拖动导出、右图待完成，18 日记录 PiFi 图 2 结果。12 月 24 日已由 Otis 端接力：F003030 工程与连线通过，并由 GPT-6.2-Astra 推进 F003527 原图配准（0.99387）。",photo:"summary",next:"tokens"},
  {name:"小蜘蛛",sub:num(last[1])+" 张目录卡",value:"+"+num(last[1]-first[1]),unit:"张目录卡",
   d:"M9 5H3v15h18V8h-9z M7 15h2l2-3 3 5 2-3h2",pos:[539,215],
   period:"12.17 — 12.18",source:`${cards.length} 条记录，首尾相隔 36 小时 27 分 42 秒。`,
   chart:spark,text:`本机扫描的目录卡从 ${num(first[1])} 增至 ${num(last[1])}，首层检查多查 ${num(last[2]-first[2])} 个。12 月 24 日由 Otis 从 45,343 张目录卡断点派 GPT-6.2-Astra 续跑守护批次并独立复核，与 PaperFigure 各自独占写入。`,
   photo:"day18",next:"timeline"},
  {name:"WeMediaBot",sub:"2 条 AutoLoop",value:"2",unit:"条独立任务",
   d:"M4 7h4c5 0 4 10 9 10h4 M18 14l3 3-3 3 M4 17h3l3-3 M14 9l2-2h5 M18 4l3 3-3 3",pos:[449,377],
   period:"12.17 — 12.18",source:"一条检查发布回执，一条验收正式版。",
   chart:()=>rows([["内容发布","仍缺公开回执"],["版本验收","109 个测试文件指纹未变"]]),
   text:"17 日汇报的三个接口均正常。18 日活动页显示发布任务仍待核对，回滚验证和全量回归也未完成。没有确认发布成功，正式版未更新。",photo:"day18",next:"handoff"},
  {name:"音频知识库",sub:total+" 条模型回执",value:num(total),unit:"条合成草稿回执",
   d:"M3 10v4 M7 5v14 M12 2v20 M17 7v10 M21 9v6",pos:[191,377],
   period:"12.12 — 12.17",source:"CodeBuddy 记录的本批调用费用均为 0 美元。",
   chart:()=>bars(audio,"12/12","12/15","每日符合条件的回执数"),
   text:`12 至 15 日，回执记录了模型和成功返回状态。17 日另核对 ${record.matched} 份素材，文件哈希全部匹配，授权待查，尚未入库。截图里另外两轮续跑仅显示时刻。`,photo:"runs",next:"tokens"},
  {name:"BotStudio",sub:`${passes} / ${checks.length} 项通过`,value:String(passes),unit:"项验收通过",
   d:"M4 5h16v14H4z M8 9l3 3-3 3 M14 15h3",pos:[101,215],
   period:"12.15 — 12.18",source:`${checks.length} 份本机验收记录的文件哈希均匹配。`,
   chart:()=>`<div class="checks" aria-hidden="true">${checks.map(()=>"<i></i>").join("")}</div><div class="axis"><span>第 1 至 16 项通过</span><span>第 17 项阻塞</span></div>`,
   text:"第 17 项需要登录认证。到 18 日，活动仍显示没有视频，原生会话记忆也未通过验收。实战测试使用 Antigravity Bot CLI，底层模型未确认。",photo:"day18",next:"handoff"}
];
let project = 0;
const paths = [
 "M320 215 Q318 122 191 53","M320 215 Q322 122 449 53","M320 215 Q415 191 539 215",
 "M320 215 Q346 325 449 377","M320 215 Q318 308 191 377","M320 215 Q225 239 101 215",
 "M320 215 Q310 325 449 377"
];
$("#wires").innerHTML = `<circle cx="320" cy="215" r="191" stroke-dasharray="2 7"/><circle cx="320" cy="215" r="128"/><circle cx="320" cy="215" r="63" stroke-dasharray="1.5 5"/>`+
  paths.map((d,i)=>`<path d="${d}" class="line" data-track="${i===6?3:i}"/>`).join("");
$("#network").insertAdjacentHTML("beforeend",projects.map((p,i)=>`<button class="node" style="left:${p.pos[0]/6.4}%;top:${p.pos[1]/4.3}%" data-index="${i}" aria-controls="detail"><span class="symbol"><svg width="21" height="21" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="${p.d}"/></svg></span><span><b>${p.name}</b><small>${p.sub}</small></span></button>`).join(""));
const sceneIDs=["papers","figures","spider","receipts","audio","review"];
function choose(i){
  project=i;
  const p=projects[i];
  all(".node").forEach((n,j)=>n.setAttribute("aria-pressed",i===j));
  all(".line").forEach(n=>n.classList.toggle("active",+n.dataset.track===i));
  $("#detail").innerHTML=`<div class="between"><h2>${p.name}</h2><span class="id">${p.period}</span></div>
   <p class="metric"><strong class="big">${p.value}</strong>${p.unit}</p>
   <p class="hint">${p.source}</p><div class="vis">${p.chart()}</div>
   <p class="description">${p.text}</p><div class="actions"><button class="primary" data-shot="${p.photo}">查看原始截图</button><a href="#${p.next}">${links[p.next]} →</a><a href="scenes.html#${sceneIDs[i]}">试试这个场景 →</a></div>`;
}
all(".node").forEach((b,i)=>b.onclick=()=>choose(i));
choose(0);
function group(key,value){
  all("[data-"+key+"]").forEach(b=>b.setAttribute("aria-pressed",b.dataset[key]===value));
}
function timeline(key){
  group("log",key);
  if(key==="spider"){
    $("#trace").innerHTML=`<p class="head">小蜘蛛 · ${cards.length} 个检查点 · 36 小时 27 分 42 秒</p><p class="note">折线按实际记录时间绘制。拖动下方滑块，逐条查看目录卡和首层检查数。</p><div class="vis">${spark()}</div><input type="range" id="scrub" aria-label="小蜘蛛检查点序号" min="1" max="${cards.length}" value="${cards.length}"><div id="chosen" aria-live="polite"></div>`;
    const scrub=$("#scrub");
    scrub.oninput=()=>{
      const [t,n,c] = cards[+scrub.value-1];
      $("#chosen").innerHTML=`<strong>第 ${scrub.value} 条　${t.slice(5).replace("T"," ")}</strong><p class="spiderRow">目录卡 ${num(n)} 张　已查首层 ${num(c)} 个</p>`;
    };
    scrub.oninput();
    return;
  }
  $("#trace").innerHTML=`<p class="head">${points.length} 个检查点 · 首尾跨度 ${duration} · 间隔中位数 ${record.median} 分钟</p>
  <p class="note">选择日期查看当日的记录时刻。检查点数与稿件数分别统计，首尾跨度包含等待。</p>
  <div class="gridtime">${stamps.map((d,i)=>{
    const n=byDay[i].length,w=n/Math.max(...byDay.map(a=>a.length))*100;
    return `<button data-day="${i}" aria-label="${d.slice(0,2)} 月 ${d.slice(3)} 日，${n} 个检查点"><b>${n}</b><span class="track"><i style="height:${w}%;--w:${w}%"></i></span>${d.replace("-","/")}</button>`;
  }).join("")}</div><div id="chosen" aria-live="polite"></div>
  <p class="note">最长间隔出现在 10 日 18:50 到 22:50。最后一个文件检查点为 18 日 16:49，活动页显示 16:50。<button class="inline" data-shot="paper">对照活动截图</button></p>`;
  all("[data-day]").forEach((b,i)=>b.onclick=()=>{
    group("day",String(i));
    $("#chosen").innerHTML=`<strong>12 月 ${stamps[i].slice(3)} 日 · ${byDay[i].length} 个检查点</strong><div class="timeRow">${byDay[i].map(t=>`<span>${t.slice(11)}</span>`).join("")}</div>`;
  });
  all("[data-day]")[stamps.length-1].click();
}
all("[data-log]").forEach(b=>b.onclick=()=>timeline(b.dataset.log));
function compare(key){
  group("compare",key);
  const t=tokens[key],chat=key==="chat";
  const line=(label,n)=>`<div class="between">${label}<b>${num(n)} Token</b></div><div class="length"><i style="width:${n/t.before*100}%"></i></div>`;
  const extra = chat?'将 05:37 汇报按截图转写，再缩成六项目摘要。可用公开的<a href="evidence/chat.txt">转写全文</a>和<a href="evidence/short.txt">摘要</a>复算。':'将 100 个本机检查点压缩成一份<a href="evidence/brief.txt">交接摘要</a>。原文仅公布文件哈希，复算原长度需要本机源文件。';
  $("#compare").innerHTML=`<div>${line(chat?"聊天转写":"检查点原文",t.before)}${line(chat?"六项目摘要":"交接摘要",t.after)}</div>
    <div><h3>少读 ${num(t.delta)} 个输入 Token（${t.percent}%）</h3><p class="description">${extra} 两份文本用 o200k_base 计数。摘要省略了细节，仅对照首条输入，未计后续补读。没有完整用量账单，无法推算历史费用或总节省量。</p></div>`;
}
all("[data-compare]").forEach(b=>b.onclick=()=>compare(b.dataset.compare));
compare("chat");
$("#audioModel").textContent=`12 月 12 至 15 日有 ${total} 条 CodeBuddy 合成草稿回执，回答标识 hy4-flash-free，用量标识 hy4flash-free。它们只对应这批草稿。12 月 17 日的素材核验另行记录。`;
$("#brief").textContent=record.brief;
$("#copy").onclick=async()=>{
  try{
    await navigator.clipboard.writeText(record.brief);
    $("#status").textContent="摘要已复制。请另行指定已授权的项目目录。";
  } catch {
    const r=document.createRange();r.selectNodeContents($("#brief"));
    const s=window.getSelection();s.removeAllRanges();s.addRange(r);
    $("#status").textContent="已选中摘要，请手动复制。";
  }
};
const gallery=["summary","day18","paper","report","harzva24","otis","parallel","eventDriven"];
$("#gallery").innerHTML=gallery.map(k=>`<button data-shot="${k}"><img src="${pic(k)}" alt=""><span>${shots[k][1]}</span><small>${shots[k][2]}</small></button>`).join("");
const dialog=$("dialog");
let current;
function show(key){
  current=key;
  $("#caption").textContent=shots[key][1];
  setZoom(false);
  $("#screen").src=pic(key);$("#screen").alt=shots[key].slice(1).join(" · ");
  $("#original").href=pic(key);
  if(!dialog.open) dialog.showModal();
  $(".viewer").scrollTo(0,0);
}
function setZoom(zoom){
  $("#zoom").setAttribute("aria-pressed",zoom);
  $("#zoom").setAttribute("aria-label",zoom?"缩回截图":"放大截图");
}
$("#zoom").onclick=e=>{
  const el=$("#zoom"), box=$(".viewer");
  const old=el.getBoundingClientRect(), zoom=el.getAttribute("aria-pressed")!=="true";
  const x=e.detail?(e.clientX-old.left)/old.width:0.5;
  const y=e.detail?(e.clientY-old.top)/old.height:0.5;
  setZoom(zoom);
  box.scrollTo(zoom?x*el.offsetWidth-box.clientWidth/2:0,zoom?y*el.offsetHeight-box.clientHeight/2:0);
};
function step(delta){
  const keys=Object.keys(shots);
  show(keys[(keys.indexOf(current)+delta+keys.length)%keys.length]);
}
document.addEventListener("click",e=>{
  const b=e.target.closest("[data-shot]");
  if(b)show(b.dataset.shot);
});
$("#previous").onclick=()=>step(-1);
$("#next").onclick=()=>step(1);
$("#dismiss").onclick=()=>dialog.close();
dialog.onkeydown=e=>{
  if(e.key==="ArrowLeft"||e.key==="ArrowRight"){
    e.preventDefault();step(e.key==="ArrowLeft"?-1:1);
  }
};
function render(){
  const hash=location.hash.slice(1);
  const selected=sceneIDs.findIndex(key=>hash==="project-"+key);
  if(selected>=0)choose(selected);
  if(hash==="spider")choose(2);
  const page=hash==="spider"?"timeline":Object.hasOwn(links,hash)?hash:"map";
  all("[data-page]").forEach(s=>s.hidden=s.dataset.page!==page);
  all("nav a").forEach(a=>a.hash==="#"+page?a.setAttribute("aria-current","page"):a.removeAttribute("aria-current"));
  if(page==="timeline")timeline(project===2?"spider":"papers");
  if(page==="handoff")$("#status").textContent="";
}
window.addEventListener("hashchange",()=>{render();if($("nav").getBoundingClientRect().top<0)$("nav").scrollIntoView()});
render();
