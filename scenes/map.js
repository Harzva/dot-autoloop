"use strict";
// The sample mirrors plugins/spider/spider.py --demo. Never use project names here.
const demoFolders = ["资料库","制作中","交付","资料库/灵感","资料库/参考","制作中/脚本","制作中/素材","交付/预览","交付/归档"];
const icon = d => `<svg aria-hidden="true" width="24" height="24" viewBox="0 0 24 24" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.7" fill="none"><path d="${d}"/></svg>`;
const folderIcon = icon("M2 6q0-2 2-2h5l3 3h8q2 0 2 2v9q0 2-2 2H4q-2 0-2-2z M2 10h20");
const $ = s=>document.querySelector(s);
const all = s=>Array.from(document.querySelectorAll(s));
function drawDemo(node) {
  const branches = demoFolders.slice(0,3).map(name=>{
    const leaves = demoFolders.filter(s=>s.startsWith(name+"/")).map(s=>
      `<div class="leaf">${folderIcon}${s.split("/")[1]}</div>`);
    return `<div class="branch"><div class="fork">${folderIcon}${name}</div><div>${leaves.join("")}</div></div>`;
  });
  node.innerHTML=`<div class="diagram"><div class="root">${folderIcon}项目</div><div class="nodeGroup">${branches.join("")}</div></div>
  <p class="mapCaption">虚构示例 · 9 个文件夹 · 2 层目录</p>`;
}
function parseMap(data) {
  if(data?.kind!=="spider-folders" || data.version!==1 || !Array.isArray(data.folders) ||
     data.folders.length>500 || typeof data.truncated!=="boolean" ||
     !Number.isSafeInteger(data.skipped) || data.skipped<0) throw Error("format");
  const tree=new Map([["",[]]]);
  for(const path of data.folders) {
    if(typeof path!=="string" || path.length>1500 || tree.has(path)) throw Error("entry");
    const parts=path.split("/");
    if(parts.length>5 || parts.some(part=>!part.trim() || part.trim().startsWith(".") ||
       /[\\:\p{C}]/u.test(part))) throw Error("path");
    parts.pop();
    const parent=parts.join("/");
    if(!tree.has(parent))throw Error("order");
    tree.get(parent).push(path);
    tree.set(path,[]);
  }
  return tree;
}
function drawTree(data,demo=false) {
  const tree=parseMap(data);
  const list=(path)=>{
    const ul=document.createElement("ul");
    for(const child of tree.get(path)){
      const nested=tree.get(child).length;
      const li=document.createElement("li");
      const row=document.createElement(nested?"button":"div");
      row.innerHTML=(nested?"<span aria-hidden='true'>▸</span>":"")+folderIcon;
      if(!nested)row.className="end";
      row.append(document.createTextNode(child.split("/").pop()));
      li.append(row);
      if(nested) {
        const sub=list(child);
        li.append(sub);
        const expand=on=>{
          sub.hidden=!on;row.setAttribute("aria-expanded",on);
          row.firstElementChild.textContent=on?"▾":"▸";
        };
        expand(tree.size<=21);
        row.onclick=()=>expand(sub.hidden);
      }
      ul.append(li);
    }
    return ul;
  };
  const caption=document.createElement("p"),wrap=document.createElement("div");
  caption.className="mapSummary";
  caption.textContent=`${demo?"虚构示例":"本地导入"} · ${tree.size-1} 个文件夹 · 跳过 ${data.skipped} 项`+
    (data.truncated?" · 已达上限，仍有未查范围":"");
  wrap.className="tree";
  if(tree.size>1)wrap.append(list(""));
  else wrap.textContent="这次没有可展示的子目录。";
  $("#localGraph").replaceChildren(caption,wrap);
  $("#demo").textContent="恢复示例图";
}
function say(id,text,bad=false) {
  const el=$(id);
  el.textContent=text;el.classList.toggle("error",bad);
}
let fileVersion=0;
function resetMap(){
  ++fileVersion;
  drawDemo($("#localGraph"));say("#fileState","");
  $("#file").value="";
  $("#demo").textContent="试用折叠树";
}
$("#file").onchange=async e=>{
  const f=e.target.files[0];
  if(!f)return;
  const version=++fileVersion;
  try{
    if(f.size>1024*1024)throw Error("size");
    const data=JSON.parse(await f.text());
    if(version!==fileVersion)return;
    drawTree(data);
    say("#fileState","仅在此页显示。目录名称不会自动填入指令。");
  }catch{
    if(version===fileVersion)say("#fileState","无法导入。请选择 1 MB 内的 Spider 目录图 JSON。当前视图未更改。",true);
  }finally{e.target.value=""}
};
$("#demo").onclick=()=>{
  if($("#localGraph .tree"))return resetMap();
  ++fileVersion;
  drawTree({version:1,kind:"spider-folders",folders:demoFolders,skipped:0,truncated:false},true);
  say("#fileState","点击上级目录可以折叠或展开。");
};
drawDemo($("#heroGraph"));
resetMap();
