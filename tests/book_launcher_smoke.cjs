const assert=require("node:assert/strict");
const fs=require("node:fs");
const path=require("node:path");
const {JSDOM,VirtualConsole}=require("jsdom");
(async()=>{
 const root=process.cwd();
 const html=fs.readFileSync(path.join(root,"index.html"),"utf8");
 assert.ok(html.includes('src="child_portrait.jpg"'));
 assert.ok(fs.existsSync(path.join(root,"assets","child_portrait.jpg")));
 assert.equal(html,fs.readFileSync(path.join(root,"assets","index.html"),"utf8"));
 const errors=[];const vc=new VirtualConsole();
 vc.on("jsdomError",e=>errors.push(e.message));vc.on("error",(...a)=>errors.push(a.map(String).join(" ")));
 const dom=new JSDOM(html,{url:"https://im-smart.local/assets/index.html",runScripts:"dangerously",pretendToBeVisual:true,virtualConsole:vc,beforeParse(w){w.scrollTo=()=>{};w.AudioContext=undefined;w.webkitAudioContext=undefined;}});
 const w=dom.window,d=w.document,intro=d.getElementById("introView"),app=d.getElementById("appShell"),grid=d.getElementById("introBooksGrid");
 const tiles=[...grid.querySelectorAll("[data-book-id]")];assert.equal(tiles.length,8);
 const expectedOrder=["science","reading","math","islamic","english","art","pe","ethics"];
 assert.deepEqual(tiles.map(tile=>tile.dataset.bookId),expectedOrder);
 const image=fs.readFileSync(path.join(root,"assets","child_portrait.jpg"));
 assert.ok(image.length>7000,"portrait asset should contain a full-resolution image");
 assert.equal(image[0],0xff);assert.equal(image[1],0xd8,"portrait must be a JPEG");
 function jpegDimensions(buf){
  let offset=2;
  const sof=new Set([0xc0,0xc1,0xc2,0xc3,0xc5,0xc6,0xc7,0xc9,0xca,0xcb,0xcd,0xce,0xcf]);
  while(offset+9<buf.length){
   if(buf[offset]!==0xff){offset++;continue;}
   const marker=buf[offset+1];offset+=2;
   if(marker===0xd9||marker===0xda)break;
   const length=buf.readUInt16BE(offset);
   if(sof.has(marker))return {height:buf.readUInt16BE(offset+3),width:buf.readUInt16BE(offset+5)};
   offset+=length;
  }
  throw new Error("JPEG dimensions not found");
 }
 const dimensions=jpegDimensions(image);
 assert.ok(dimensions.height>dimensions.width*1.3,"portrait must have a vertical aspect ratio");
 const tested=[];
 for(const original of tiles){
  const id=original.dataset.bookId;w.openIntro();
  grid.querySelector('[data-book-id="'+id+'"]').dispatchEvent(new w.MouseEvent("click",{bubbles:true,cancelable:true,view:w}));
  assert.ok(intro.classList.contains("hidden"),"launcher should hide "+id);
  assert.equal(w.getComputedStyle(intro).display,"none","launcher must be visually hidden "+id);
  assert.ok(!app.classList.contains("hidden"),"app shell should show "+id);
  assert.ok(d.querySelectorAll("#unitsGrid .unit-card").length>0,"units should render "+id);
  const chapter=d.querySelector("#unitsGrid [data-chapter-id]");assert.ok(chapter,"chapter should exist "+id);
  chapter.dispatchEvent(new w.MouseEvent("click",{bubbles:true,cancelable:true,view:w}));
  assert.ok(!d.getElementById("chapterView").classList.contains("hidden"),"chapter should open "+id);
  assert.ok(d.querySelectorAll("#learnSection .lesson-card").length>0,"lesson should render "+id);
  tested.push(id);w.goHome();
  assert.ok(!d.getElementById("homeView").classList.contains("hidden"),"book home should return "+id);
  w.openIntro();
  assert.notEqual(w.getComputedStyle(intro).display,"none","launcher must reopen "+id);
 }
 assert.equal(tested.length,8);if(errors.length)throw new Error(errors.join("\n"));
 w.close();console.log("PASS: all eight books, chapters, lessons and launcher transitions verified; portrait "+dimensions.width+"x"+dimensions.height+": "+tested.join(", "));
})().catch(e=>{console.error(e);process.exitCode=1;});
