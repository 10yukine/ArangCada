(() => {
  'use strict';
  document.querySelectorAll('[data-calamba-atlas]').forEach(atlas => {
    if (atlas.classList.contains('acx-interactive')) return;
    const $ = selector => atlas.querySelector(selector);
    const stage = $('[data-acx-stage]');
    const svg = $('[data-acx-map]');
    const camera = $('[data-acx-camera]');
    let bounds;
    const landShape=svg.querySelector('#acx-shape');
    let landSamples;
    const select = $('[data-acx-select]');
    const selected = $('[data-acx-selected]');
    const status = $('[data-acx-status]');
    const hoverLabel = $('[data-acx-hover]');
    const plus = $('[data-acx-change="+1"]');
    const minus = $('[data-acx-change="-1"]');
    const regions = new Map(Array.from(atlas.querySelectorAll('[data-acx-region]'), el => [el.dataset.acxRegion, el]));
    const reduced = matchMedia('(prefers-reduced-motion: reduce)');
    // Camera uses stage CSS pixels. All input derives the same world to viewport transform.
    const pointers = new Map();
    let w = 1, h = 1, base = 1, current = {x: 0, y: 0, s: 1};
    let raf = 0, focused = '', action = null, hovered = null, hoveredName = '';
    const MAX_ZOOM = 36;
    const clamp = (n, low, high) => Math.max(low, Math.min(n, high));
    const mix = (a, b, p) => a + (b - a) * p;
    const center = (v = current) => ({x: (w/2 - v.x) / v.s, y: (h/2 - v.y) / v.s});
    const at = (point, s, viewportX = w/2, viewportY = h/2) => ({x: viewportX - point.x * s, y: viewportY - point.y * s, s});
    const worldPoint = (point, v = current) => ({x: (point.x - v.x) / v.s, y: (point.y - v.y) / v.s});
    const midpoint = b => ({x: b.x + b.width/2, y: b.y + b.height/2});
    const whole = () => at(midpoint(bounds), base);
    const scaleLimit = s => clamp(s, base, MAX_ZOOM * base);

    function paint(v) {
      current = v;
      camera.setAttribute('transform', `translate(${v.x} ${v.y}) scale(${v.s})`);
      plus.disabled = v.s >= MAX_ZOOM * base * (1 - 1e-6);
      minus.disabled = v.s <= base * (1 + 1e-6);
    }
    function stop() { cancelAnimationFrame(raf); raf = 0; }
    function transition(next) {
      stop();
      if (reduced.matches) return paint(next);
      const from = center(), to = center(next), s0 = Math.log(current.s), s1 = Math.log(next.s), start = performance.now();
      function frame(now) {
        const u = clamp((now - start) / 340, 0, 1);
        if (u === 1) { raf = 0; paint(next); return; }
        const p = 1 - Math.pow(1 - u, 3);
        paint(at({x: mix(from.x, to.x, p), y: mix(from.y, to.y, p)}, Math.exp(mix(s0, s1, p))));
        raf = requestAnimationFrame(frame);
      }
      raf = requestAnimationFrame(frame);
    }
    function regionView(item) {
      const b = item.getBBox();
      return at(midpoint(b), scaleLimit(Math.min(w * .60 / b.width, h * .70 / b.height)));
    }
    function openRegion(key) {
      const item = regions.get(key);
      focused = item ? key : '';
      select.value = focused;
      if (item) {
        selected.setAttribute('d', item.getAttribute('d'));
        selected.setAttribute('visibility','visible');
        status.textContent = item.dataset.acxName;
        transition(regionView(item));
      } else {
        selected.removeAttribute('d');
        selected.setAttribute('visibility','hidden');
        status.textContent = 'Calamba City';
        transition(whole());
      }
      clearHover();
    }
    function resize() {
      const width = stage.clientWidth, height = stage.clientHeight;
      if (width < 1 || height < 1 || (w === width && h === height && w > 1)) return;
      bounds = svg.querySelector('#acx-shape').getBBox();
      if (!bounds.width || !bounds.height) return;
      const relativeScale = current.s / base, viewCenter = center(), wasSized = w > 1;
      stop(); w = width; h = height;
      const padding = Math.min(58, Math.max(24, Math.min(w,h) * .10));
      base = Math.min((w-2*padding)/bounds.width, (h-2*padding)/bounds.height);
      svg.setAttribute('viewBox', `0 0 ${w} ${h}`);
      if (!wasSized || (relativeScale <= 1.0001 && !focused)) paint(whole());
      else if (focused && regions.has(focused)) paint(regionView(regions.get(focused)));
      else paint(at(viewCenter, scaleLimit(relativeScale * base)));
    }
    function point(event) {
      const r = svg.getBoundingClientRect();
      return {x:event.clientX-r.left,y:event.clientY-r.top};
    }

    const inside = p => landShape.isPointInFill(new DOMPoint(p.x,p.y));
    const screenAt = (p,v=current) => ({x:v.x+p.x*v.s,y:v.y+p.y*v.s});
    // Begin at the visual center. Rounded-square sample zones retain meaningful
    // land, not merely part of its rectangle or a one-pixel shoreline corner.
    const centerGrid=[.50,.39,.61,.27,.73,.16,.84];
    function visibleInterior(v) {
      for(const fy of centerGrid)for(const fx of centerGrid) {
        const at={x:w*fx,y:h*fy};
        if(inside(worldPoint(at,v)))return at;
      }
      return null;
    }
    function validateAnchor(screen, v=current) {
      const world=worldPoint(screen,v);
      if(inside(world))return {world,screen};
      const visual=visibleInterior(v);
      if(visual)return {world:worldPoint(visual,v),screen:visual};
      // Exact in-land fallback if the district bevel only crosses between samples.
      // Seeds are real points inside the city mask, not a bounding-box assumption.
      if(!landSamples){
        const points=[];
        for(let y=.015;y<1;y+=.035)for(let x=.015;x<1;x+=.035){
          const p={x:bounds.x+x*bounds.width,y:bounds.y+y*bounds.height};
          if(inside(p))points.push(p);
        }
        landSamples=points;
      }
      const among=landSamples.map(world=>({world,screen:screenAt(world,v)}));
      const margin=3;
      const shown=among.filter(({screen:s})=>s.x>=margin&&s.y>=margin&&s.x<=w-margin&&s.y<=h-margin);
      const closest=(xs)=>xs.reduce((best,q)=>{
        const d=s=>Math.hypot(s.x-w/2,s.y-h/2);
        return !best||d(q.screen)<d(best.screen)?q:best;
      },null);
      return closest(shown)||{world:closest(among).world,screen:{x:w/2,y:h/2}};
    }
    function zoom(s, origin) {
      const scale=scaleLimit(s), a=validateAnchor(origin);
      let v=at(a.world,scale,a.screen.x,a.screen.y);
      if(!visibleInterior(v)){
        const b=validateAnchor({x:w/2,y:h/2});
        v=at(b.world,scale,b.screen.x,b.screen.y);
      }
      paint(keepLand(v));
    }
    function keepLand(v) {
      if(visibleInterior(v))return v;
      const from=current;
      if(!visibleInterior(from)){
        const a=validateAnchor({x:w/2,y:h/2},v);
        return at(a.world,v.s);
      }
      // Clamp only the portion of a pan/pinch that would lose the city. Starting
      // from the currently visible camera makes reversal immediate at the edge.
      let lo=0,hi=1,safe=from;
      for(let i=0;i<9;i++){
        const k=(lo+hi)/2;
        const test={x:mix(from.x,v.x,k),y:mix(from.y,v.y,k),s:mix(from.s,v.s,k)};
        if(visibleInterior(test)){lo=k;safe=test;}else hi=k;
      }
      return safe;
    }

    select.addEventListener('change', () => openRegion(select.value));
    // Coarse-pointer gesture handling must not depend on a synthetic mouse click
    // arriving after a touch pan. The native click still serves keyboard and mouse.
    function control(button, run) {
      let touch, handledAt = -Infinity;
      button.addEventListener('pointerdown', e => {
        if (e.pointerType === 'touch' && e.isPrimary && !button.disabled)
          touch = {id:e.pointerId,x:e.clientX,y:e.clientY};
      });
      button.addEventListener('pointercancel', () => { touch = null; });
      button.addEventListener('pointerup', e => {
        if (!touch || touch.id !== e.pointerId) return;
        const start = touch;
        touch = null;
        const hit = document.elementFromPoint(e.clientX,e.clientY);
        if (button.disabled || pointers.size || !button.contains(hit) || Math.hypot(e.clientX-start.x,e.clientY-start.y)>9) return;
        handledAt = performance.now();
        run();
      });
      button.addEventListener('click', e => {
        if (e.detail && (e.pointerType==='touch' || e.sourceCapabilities?.firesTouchEvents) && performance.now()-handledAt<1200) return;
        run();
      });
    }
    control($('[data-acx-reset]'), () => openRegion(''));
    [plus,minus].forEach(button => control(button, () => {
      stop(); zoom(current.s * Math.pow(1.45, Number(button.dataset.acxChange)), {x:w/2,y:h/2});
    }));
    atlas.querySelectorAll('[data-acx-layer]').forEach(el => {
      el.addEventListener('change',() => atlas.toggleAttribute('data-acx-hide-' + el.dataset.acxLayer,!el.checked));
    });

    // Keep browser pinch/zoom shortcuts intact outside the map (and Ctrl/⌘-wheel on it).
    // Normal wheel scroll is map zoom only while the cursor is inside the cartographic surface.
    stage.addEventListener('wheel', e => {
      if (e.ctrlKey || e.metaKey || !e.cancelable) return;
      e.preventDefault();
      stop(); clearHover();
      const gain = e.deltaMode === 1 ? 18 : e.deltaMode === 2 ? h : 1;
      const delta = clamp(e.deltaY * gain, -350, 350);
      zoom(current.s * Math.exp(-delta * .0022), point(e));
    }, {passive:false});
    stage.addEventListener('keydown', e => {
      if (e.target !== stage || e.altKey || e.ctrlKey || e.metaKey) return;
      const k = e.key;
      const di = {ArrowLeft:[45,0], ArrowRight:[-45,0], ArrowUp:[0,45], ArrowDown:[0,-45]}[k];
      if (di) { e.preventDefault(); stop(); paint(keepLand({...current,x:current.x+di[0],y:current.y+di[1]})); }
      else if (['+','=','-','_'].includes(k)) { e.preventDefault(); stop(); zoom(current.s * Math.pow(1.45, k==='+' || k==='=' ? 1 : -1), {x:w/2,y:h/2}); }
      else if (k==='Home' || k==='0') { e.preventDefault(); openRegion(''); }
    });

    function clearHover() {
      if (hovered) hovered.classList.remove('acx-hovered');
      hovered = null; hoveredName = ''; hoverLabel.hidden = true;
    }
    function updateHover(e) {
      if (e.pointerType !== 'mouse' || pointers.size || e.target.closest('button')) return clearHover();
      const key = e.target.closest('[data-acx-region]')?.dataset.acxRegion;
      const item = regions.get(key);
      if (!item || key === focused) return clearHover();
      if (hovered !== item) { clearHover(); hovered = item; item.classList.add('acx-hovered'); }
      const p = point(e), name = item.dataset.acxName;
      if (name !== hoveredName) hoverLabel.textContent = hoveredName = name;
      hoverLabel.hidden = false;
      hoverLabel.style.left = Math.max(3, Math.min(w-hoverLabel.offsetWidth-4,p.x+14))+'px';
      hoverLabel.style.top = Math.max(3, Math.min(h-hoverLabel.offsetHeight-4,p.y+13))+'px';
    }
    function track(moved = false) {
      const pts = [...pointers.values()];
      if (!pts.length) { action = null; stage.classList.remove('acx-dragging'); return; }
      if (pts.length === 1) { action = {moved, p:pts[0], v:current}; return; }
      const [a,b] = pts, p = {x:(a.x+b.x)/2,y:(a.y+b.y)/2};
      const anchor=validateAnchor(p);
      action = {moved:true, distance:Math.max(2,Math.hypot(a.x-b.x,a.y-b.y)), p, v:current, anchor};
      stage.classList.add('acx-dragging');
    }
    stage.addEventListener('pointerdown', e => {
      if (e.target.closest('button') || e.button !== 0 || pointers.size >= 2) return;
      stop(); clearHover();
      const existing = pointers.size > 0;
      pointers.set(e.pointerId,point(e));
      stage.setPointerCapture(e.pointerId);
      if (!existing && e.pointerType === 'mouse') stage.focus({preventScroll:true});
      track(existing);
    });
    stage.addEventListener('pointermove', e => {
      if (!pointers.has(e.pointerId)) return updateHover(e);
      pointers.set(e.pointerId,point(e));
      if (!action) return;
      if (pointers.size === 1) {
        const [p] = pointers.values(), dx = p.x-action.p.x, dy=p.y-action.p.y;
        if (!action.moved && Math.hypot(dx,dy) < (e.pointerType==='touch' ? 9 : 6)) return;
        action.moved = true; stage.classList.add('acx-dragging');
        paint(keepLand({...action.v,x:action.v.x+dx,y:action.v.y+dy}));
      } else {
        const [a,b] = pointers.values();
        const p = {x:(a.x+b.x)/2,y:(a.y+b.y)/2};
        const s = scaleLimit(action.v.s * Math.hypot(a.x-b.x,a.y-b.y) / action.distance);
        const a0=action.anchor;
        paint(keepLand(at(a0.world,s,a0.screen.x+p.x-action.p.x,a0.screen.y+p.y-action.p.y)));
      }
    });
    function end(e, acceptClick) {
      if (!pointers.has(e.pointerId)) return;
      const p = point(e);
      const click = acceptClick && pointers.size === 1 && action && !action.moved
        && Math.hypot(p.x-action.p.x,p.y-action.p.y) < (e.pointerType==='touch'?9:6);
      pointers.delete(e.pointerId); track(true);
      if (click) {
        const hit = document.elementFromPoint(e.clientX,e.clientY)?.closest('[data-acx-region]');
        if (hit && atlas.contains(hit)) openRegion(hit.dataset.acxRegion);
      }
    }
    stage.addEventListener('pointerup', e => end(e,true));
    stage.addEventListener('pointercancel', e => end(e,false));
    stage.addEventListener('lostpointercapture', e => end(e,false));
    stage.addEventListener('pointerleave', clearHover);
    stage.tabIndex = 0; atlas.classList.add('acx-interactive');
    atlas.querySelectorAll('[data-acx-controls]').forEach(el => { el.hidden = false; });
    if ('ResizeObserver' in window) new ResizeObserver(resize).observe(stage);
    else window.addEventListener('resize',resize,{passive:true});
    resize();
  });
})();


const journeyTurns={"step":10,"frames":["/assets/turn/v1/00.webp","/assets/turn/v1/01.webp","/assets/turn/v1/02.webp","/assets/turn/v1/03.webp","/assets/turn/v1/04.webp","/assets/turn/v1/05.webp","/assets/turn/v1/06.webp","/assets/turn/v1/07.webp","/assets/turn/v1/08.webp","/assets/turn/v1/09.webp","/assets/turn/v1/10.webp","/assets/turn/v1/11.webp","/assets/turn/v1/12.webp","/assets/turn/v1/13.webp","/assets/turn/v1/14.webp","/assets/turn/v1/15.webp","/assets/turn/v1/16.webp","/assets/turn/v1/17.webp","/assets/turn/v1/18.webp","/assets/turn/v1/19.webp","/assets/turn/v1/20.webp","/assets/turn/v1/21.webp","/assets/turn/v1/22.webp","/assets/turn/v1/23.webp","/assets/turn/v1/24.webp","/assets/turn/v1/25.webp","/assets/turn/v1/26.webp","/assets/turn/v1/27.webp","/assets/turn/v1/28.webp","/assets/turn/v1/29.webp","/assets/turn/v1/30.webp","/assets/turn/v1/31.webp","/assets/turn/v1/32.webp","/assets/turn/v1/33.webp","/assets/turn/v1/34.webp","/assets/turn/v1/35.webp"]};
function makeScore(button) {
  const Constructor = window.AudioContext || window.webkitAudioContext;
  if(!Constructor)return ()=>{};
  let ctx,enabled=false,master;
  button.hidden=false;
  function note(hz,delay=0,len=.22,type='sine',gain=.13,last=hz){
    const start=ctx.currentTime+delay,osc=ctx.createOscillator(),env=ctx.createGain();
    osc.type=type;osc.frequency.setValueAtTime(hz,start);osc.frequency.exponentialRampToValueAtTime(last,start+len);
    env.gain.setValueAtTime(.00001,start);env.gain.linearRampToValueAtTime(gain,start+.009);env.gain.exponentialRampToValueAtTime(.00001,start+len);
    osc.connect(env);env.connect(master);osc.start(start);osc.stop(start+len+.02);
  }
  function sound(id){
    if(!enabled||!ctx||ctx.state!=='running')return;
    if(id===0){note(330);note(495,.075,.35)}
    if(id===1){note(680,0,.22,'sine',.13,758);note(1140,.052,.15,'sine',.045)}
    if(id===2){for(let i=0;i<6;i++)note(700+i*45,i*.028,.05,'triangle',.043,150);note(480,.19,.12)}
    if(id===3){note(370);note(555,.07,.28)}
    if(id===4){note(440);note(554,.065,.31);note(660,.13,.47)}
  }
  button.addEventListener('click',async()=>{
    try{
      if(!ctx){ctx=new Constructor();master=ctx.createGain();master.gain.value=.43;master.connect(ctx.destination)}
      enabled=!enabled;
      button.setAttribute('aria-pressed',String(enabled));
      button.title=enabled?'Mute sound':'Enable sound';
      button.setAttribute('aria-label',button.title);
      if(enabled){await ctx.resume();sound(0)}else await ctx.suspend();
    }catch{enabled=false;button.hidden=true;}
  });
  return sound;
}

function makeJourneyTactile(cancelScroll,reduce) {
  const turn=document.querySelector('[data-trike-spin]'), v=turn.closest('.vehicle');
  const canvas=v.querySelector('canvas'), ctx=canvas.getContext('2d');
  const flick=document.querySelector('[data-receipt-flick]'),paper=document.getElementById('paper');
  const frames=journeyTurns.frames, n=frames.length;
  const limit=(x,a,b)=>Math.max(a,Math.min(b,x));
  const unit=x=>((x%360)+360)%360, key=i=>((i%n)+n)%n;
  const ease=(a,b,x)=>{const u=limit((x-a)/(b-a),0,1);return u*u*(3-2*u);};
  let g=0, userAngle=0, shownAngle=0, trikeRaf=0, track=null, turnEnabled=true, lastPaint='', queued=false;
  let paperPose=null, toss=null, paperRaf=0, blockClickUntil=0;
  let dx=0,dy=0,r=0,px=0,py=0,rv=0;
  // turn-loader:start
  // Frames load nearest-first from the angle being shown, two at a time, so
  // on a slow connection the frame a drag needs arrives before the others,
  // and a frame far behind the drag stops holding the link. While a frame is
  // still loading, the nearest one already loaded stands in for it.
  function makeTurnLoader(frames,onReady,{concurrent=2,makeImage=()=>new Image(840,704)}={}){
    const n=frames.length, slots=new Array(n).fill(null), key=i=>((i%n)+n)%n;
    let want=0, busy=0, started=false;
    const dist=(a,b)=>{const d=Math.abs(a-b)%n;return Math.min(d,n-d);};
    function load(i){
      const rec={image:makeImage(),ready:false,failed:false};
      slots[i]=rec;busy++;
      rec.image.decoding='async';
      rec.image.onload=()=>{rec.ready=true;busy--;onReady(i);pump();};
      rec.image.onerror=()=>{rec.failed=true;busy--;pump();};
      rec.image.src=frames[i];
    }
    function pump(){
      if(!started)return;
      for(let i=0;i<n;i++){
        const r=slots[i];
        if(r&&!r.ready&&!r.failed&&dist(i,want)>3){r.image.onload=r.image.onerror=null;r.image.src='';slots[i]=null;busy--;}
      }
      for(let d=0;d<=n>>1&&busy<concurrent;d++){
        for(const j of d?[want+d,want-d]:[want]){const k=key(j);if(!slots[k]&&busy<concurrent)load(k);}
      }
    }
    return {
      start(){if(!started){started=true;pump();}},
      aim(i){i=key(i);if(i!==want){want=i;pump();}},
      warm(i){i=key(i);if(!slots[i])load(i);},
      get(i){const r=slots[key(i)];return r&&r.ready?r:null;},
      nearest(i){
        i=key(i);
        for(let d=0;d<=n>>1;d++)for(const j of d?[i+d,i-d]:[i]){const r=slots[key(j)];if(r&&r.ready)return {index:key(j),record:r};}
        return null;
      },
    };
  }
  // turn-loader:end
  const frameLoader=makeTurnLoader(frames,()=>{if(!queued){queued=true;requestAnimationFrame(()=>{queued=false;showTurn();});}});
  function drawTurn(a) {
    const yaw=unit(a);
    const actual=Math.round(yaw)%360;
    turn.setAttribute('aria-valuenow',String(actual));
    turn.setAttribute('aria-valuetext',actual===0?'Original view':actual+' degrees around');
    v.dataset.turnAngle=yaw.toFixed(2);
    if(!ctx || yaw<.12 || yaw>359.88){
      canvas.hidden=true;v.removeAttribute('data-turned');v.dataset.turnFrame='0';lastPaint='';return;
    }
    const i=key(Math.floor(yaw/journeyTurns.step+.5));
    frameLoader.aim(i);
    // Each slot is an actual render of this object. Cross-blending adjacent
    // angles would show two roofs/wheels when the model is held still, so a
    // missing frame is replaced by the nearest whole one, never a blend.
    const exact=frameLoader.get(i), shown=exact?{index:i,record:exact}:frameLoader.nearest(i);
    if(!shown)return;
    const fram=shown.index, paintKey='frame:'+fram;
    if(paintKey===lastPaint)return;
    lastPaint=paintKey;
    ctx.clearRect(0,0,840,704);
    ctx.globalAlpha=1;ctx.globalCompositeOperation='source-over';
    ctx.drawImage(shown.record.image,0,0,840,704);
    canvas.hidden=false;v.setAttribute('data-turned','');v.dataset.turnFrame=String(fram);
  }
  function showTurn(){
    const shortest=((unit(userAngle)+180)%360)-180;
    shownAngle=g<.007?userAngle:shortest*(1-ease(.008,.165,g));
    drawTurn(shownAngle);
  }
  function stopTurn(){cancelAnimationFrame(trikeRaf);trikeRaf=0;}
  function rotate(a){userAngle=a;showTurn();}
  function exactTurn(){rotate(Math.round(userAngle/journeyTurns.step)*journeyTurns.step);}
  function coast(v0) {
    if(reduce.matches){exactTurn();return;}
    stopTurn();
    let last=performance.now(),elapsed=0,vel=limit(v0,-520,520);
    function next(now){
      const dt=Math.min(.035,Math.max(0,(now-last)/1000));last=now;elapsed+=dt;
      if(!turnEnabled||Math.abs(vel)<8||elapsed>.78){trikeRaf=0;if(turnEnabled)exactTurn();return;}
      rotate(userAngle+dt*vel);vel*=Math.exp(-5.3*dt);
      trikeRaf=requestAnimationFrame(next);
    }
    trikeRaf=requestAnimationFrame(next);
  }
  function pointerBase(el,e) {
    el.setPointerCapture(e.pointerId);
    if(e.pointerType==='mouse')el.focus({preventScroll:true});
    return {id:e.pointerId,x:e.clientX,y:e.clientY,a:userAngle,last:e.clientX,ts:performance.now(),speed:0,moved:false};
  }
  turn.addEventListener('pointerdown',e=>{
    if(e.button!==0||!e.isPrimary||!turnEnabled)return;
    stopTurn();cancelScroll();track=pointerBase(turn,e);
    frameLoader.start();frameLoader.aim(Math.round(unit(userAngle)/journeyTurns.step));
  });
  turn.addEventListener('pointermove',e=>{
    if(track?.id!==e.pointerId)return;
    const x=e.clientX-track.x,y=e.clientY-track.y;
    if(!track.moved && (Math.abs(x)<5||Math.abs(x)<Math.abs(y)*.79))return;
    track.moved=true;turn.classList.add('is-grabbing');
    const now=performance.now();
    track.speed=track.speed*.44+(e.clientX-track.last)/Math.max(.008,(now-track.ts)/1000)*.56;
    track.last=e.clientX;track.ts=now;
    rotate(track.a-x*.64);
  });
  function turnEnd(e,allow) {
    if(track?.id!==e.pointerId)return;
    const was=track;track=null;turn.classList.remove('is-grabbing');
    if(allow&&was.moved&&performance.now()-was.ts<95)coast(-was.speed*.60);
    else if(was.moved)exactTurn();
  }
  turn.addEventListener('pointerup',e=>turnEnd(e,true));
  turn.addEventListener('pointercancel',e=>turnEnd(e,false));
  turn.addEventListener('lostpointercapture',e=>turnEnd(e,false));
  turn.addEventListener('keydown',e=>{
    if(!['ArrowLeft','ArrowRight','ArrowUp','ArrowDown','Home','End'].includes(e.key))return;
    if(e.ctrlKey||e.metaKey||e.altKey)return;
    e.preventDefault();e.stopPropagation();
    cancelScroll();stopTurn();
    const key=e.key;
    rotate(key==='Home'?0:key==='End'?350:userAngle+(key==='ArrowLeft'||key==='ArrowUp'?10:-10));
  });
  if(ctx){
    turn.hidden=false;
    const warm=()=>{frameLoader.warm(0);frameLoader.warm(1);frameLoader.warm(35);};
    if(window.requestIdleCallback)requestIdleCallback(warm,{timeout:350});else setTimeout(warm,120);
    // The frames are separate files (assets/turn/v1). Start loading the rest
    // the first time someone reaches for the control, not on page load.
    for(const type of ['pointerenter','pointerdown','focus','touchstart'])turn.addEventListener(type,()=>frameLoader.start(),{once:true,passive:true});
  }

  let active=false,scale=1;flick.disabled=true;
  const tray=paper.parentElement,scene=tray.closest('.ride-stage'),controls=scene.querySelector('.copy');
  function limits() {
    const a=tray.getBoundingClientRect(),b=scene.getBoundingClientRect();
    const midX=a.left+a.width*.5,midY=a.top+a.height*.4;
    const small=innerWidth<600, padX=Math.min(a.width*.35,(small?.11:.075)*innerWidth);
    const padY=Math.min(a.height*.38,(small?.15:.13)*innerHeight);
    return [padX-midX,innerWidth-padX-midX,b.top+padY-midY,b.bottom-padY-midY];
  }
  function apply(){
    const w=paper.offsetWidth||1,tilt=limit(dx/w*18+r,-39,39),bend=limit(-px*.008,-24,24);
    const a=tray.getBoundingClientRect(),c=controls.querySelector('.panel[aria-hidden="false"]')?.getBoundingClientRect();
    const midX=a.left+a.width*.5+dx,midY=a.top+a.height*.5+dy,reachX=scale*a.width*.62,reachY=scale*a.height*.64;
    const overText=!!(c&&midX-reachX<c.right+12&&midX+reachX>c.left-12&&midY-reachY<c.bottom+8&&midY+reachY>c.top-8);
    paper.toggleAttribute('data-copy-behind',overText);
    paper.style.transform='translate3d('+dx+'px,'+dy+'px,0) rotateZ('+tilt+'deg) rotateY('+bend+'deg) rotateX('+limit(py*.007,-21,21)+'deg) scale('+scale+')';
    paper.style.setProperty('--curl',String(limit(.18+Math.abs(tilt)*.018+Math.abs(bend)*.022,0,1)));
  }
  function stopPaper(){
    const moved=!!(paperRaf||toss||dx||dy);
    cancelAnimationFrame(paperRaf);paperRaf=0;
    const capture=toss?.id;toss=null;
    if(capture!==undefined&&flick.hasPointerCapture(capture))flick.releasePointerCapture(capture);
    flick.classList.remove('is-grabbing');
    dx=dy=r=px=py=rv=0;scale=1;
    paper.style.transform='';paper.style.removeProperty('--curl');
    for(const key of ['data-flight','data-copy-behind'])paper.removeAttribute(key);
    return moved;
  }
  function launch(free=.43){
    if(reduce.matches||!active)return stopPaper();
    paper.dataset.flight='air';
    const edges=limits(),start=performance.now(),home=start+free*1000;let last=start;
    function frame(now){
      const dt=limit((now-last)/1000,.001,.032);last=now;
      if(!active||now-home>1150)return stopPaper();
      if(now<home){
        const drag=Math.exp(-1.2*dt);
        px*=drag;py=py*drag+dt*190;dx+=px*dt;dy+=py*dt;r+=rv*dt;rv*=Math.exp(-3.2*dt);
        if(dx<edges[0]||dx>edges[1]){dx=limit(dx,edges[0],edges[1]);px*= -.28;rv*= -.45}
        if(dy<edges[2]||dy>edges[3]){dy=limit(dy,edges[2],edges[3]);py*= -.24}
        scale+=(.72-scale)*Math.min(1,dt*16);
      }else{
        // Reacquire the tray without an abrupt speed or angle reset.
        px+=(-dx*107-19*px)*dt;py+=(-dy*110-20*py)*dt;rv+=(-r*109-16*rv)*dt;
        dx+=px*dt;dy+=py*dt;r+=rv*dt;
        scale+=(1-scale)*Math.min(1,dt*10);
        if(Math.hypot(dx,dy)<.8&&Math.abs(r)<1&&scale>.999)return stopPaper();
      }
      apply();paperRaf=requestAnimationFrame(frame);
    }
    paperRaf=requestAnimationFrame(frame);
  }
  flick.addEventListener('pointerdown',e=>{
    if(!active||e.button!==0||!e.isPrimary)return;
    cancelScroll();cancelAnimationFrame(paperRaf);paperRaf=0;
    toss=Object.assign(pointerBase(flick,e),{ox:dx,oy:dy,lastY:e.clientY,px:0,py:0,bounds:limits()});
  });
  flick.addEventListener('pointermove',e=>{
    if(toss?.id!==e.pointerId)return;
    const x=e.clientX-toss.x,y=e.clientY-toss.y;
    if(!toss.moved&&Math.hypot(x,y)<4)return;
    if(!toss.moved)paper.dataset.flight='held';
    flick.classList.add('is-grabbing');toss.moved=true;
    const now=performance.now(),dt=limit((now-toss.ts)/1000,.007,.085),v=Math.max(innerWidth,innerHeight);
    toss.px=limit(.34*toss.px+.66*(e.clientX-toss.last)/dt,-3.2*v,3.2*v);
    toss.py=limit(.34*toss.py+.66*(e.clientY-toss.lastY)/dt,-2.6*v,2.6*v);
    toss.last=e.clientX;toss.lastY=e.clientY;toss.ts=now;
    dx=limit(x+toss.ox,...toss.bounds.slice(0,2));dy=limit(y+toss.oy,...toss.bounds.slice(2));
    px=toss.px;py=toss.py;
    r=limit(x*.051,-13,13);scale=1-.18*ease(10,Math.max(70,paper.offsetWidth*.9),Math.hypot(dx,dy));apply();
  });
  function release(e){
    if(toss?.id!==e.pointerId)return;
    const old=toss;toss=null;flick.classList.remove('is-grabbing');
    if(!old.moved){if(dx||dy||r)launch(0);return}
    blockClickUntil=performance.now()+290;
    const quick=performance.now()-old.ts<130&&e.type==='pointerup';
    px=quick?old.px*1.22:0;py=quick?old.py:0;rv=limit(px*.04,-98,98);
    launch(quick&&Math.hypot(px,py)>260?.56:.1);
  }
  for(const type of ['pointerup','pointercancel','lostpointercapture'])flick.addEventListener(type,release);
  flick.addEventListener('click',()=>{
    if(!active||performance.now()<blockClickUntil)return;
    cancelScroll();stopPaper();rv=-60;px=-Math.max(530,innerWidth*.9);py=-Math.min(165,innerHeight*.2);launch(.38);
  });
  return {resetPaper:stopPaper,scene(t,paperActive){
    g=t;
    const next=t<.125&&!!ctx;
    if(next!==turnEnabled){
      turnEnabled=next;turn.hidden=!next;
      if(!next){stopTurn();track=null;turn.classList.remove('is-grabbing')}
    }
    if(t>.19&&userAngle)rotate(0);else if(userAngle)showTurn();
    if(paperActive!==active){active=paperActive;flick.disabled=!active;if(!active)stopPaper();}
  }};
}

(()=> {
'use strict';
const $=s=>document.querySelector(s),all=s=>Array.from(document.querySelectorAll(s)),id=s=>document.getElementById(s);
const root=document.documentElement,stage=$('.ride-stage'),plate=$('.plate'),panels=all('.panel'),hold=$('.hold'),nav=all('.stops a'),dock=$('.console');
const scheme=matchMedia('(prefers-color-scheme: dark)'),reduce=matchMedia('(prefers-reduced-motion: reduce)');
const isTall=matchMedia('(max-width:760px),(max-width:960px) and (max-aspect-ratio:5/6)'),wideShort=matchMedia('(min-width:700px) and (max-height:525px) and (orientation:landscape)');
const motionIds=['home',...panels.slice(1).map(n=>n.id)],anchors=motionIds.map((_,i)=>{const a=document.createElement('span');a.style.setProperty('--i',i);$('.anchors').append(a);return a;});
let active=false,first=true,stride=1,zoomed=0,progress=-1,shown=-1,focusAfter=-1,scheduled=0;
let rolling=0,elapsed=0,rideRaf=0,ridePos=.42,move=0,settleTimer=0;
const clip=(v,a=0,b=1)=>Math.max(a,Math.min(b,v)),lerp=(a,b,t)=>a+(b-a)*t;
const step=(a,b,x)=>{const t=clip((x-a)/(b-a));return t*t*(3-2*t)};
const blend=(a,b,t)=>[lerp(a[0],b[0],t),lerp(a[1],b[1],t)];
const fmt=n=>Math.round(n*100)/100, translate=(x,y)=>'translate('+fmt(x)+','+fmt(y)+')';
const attr=(n,key,value)=>{if(n.getAttribute(key)!==String(value))n.setAttribute(key,value)};
const pose=(name,v)=>attr(id(name),'transform',v),alpha=(name,n)=>attr(id(name),'opacity',clip(n).toFixed(3));
const sound=makeScore(id('volume')),touchables=makeJourneyTactile(cancel,reduce);
const vehicle=$('.vehicle'),hint=$('.turn-note'),paper=$('.paper-wrap'),mapHit=$('.map-hit'),note=$('.map-note'),caption=$('.track-caption');
const watch=id('watch'),roll=id('roll'),tripBtn=$('[data-run-ride]'),slider=id('ride-progress'),fleet=$('.fleet'),stills=all('.fleet canvas');
const map=id('interactive-map'),credits=id('credits'),isModal=()=>map.open||credits.open;
const motionControls=[watch,tripBtn,dock];
const jump=y=>scrollTo({top:y,behavior:'instant'});
// appearance.js owns the preference. Resolve System for the illustrated day/night scenes.
root.classList.add('js');
function syncSceneTheme(){
  const mode=$('[data-appearance]').value;
  const dark=mode==='dark'||(mode==='system'&&scheme.matches);
  root.dataset.theme=dark?'dark':'light';
  $('meta[name="theme-color"]').content=dark?'#0a1321':'#fafbfd';
}
document.addEventListener('DOMContentLoaded',syncSceneTheme);
document.addEventListener('change',e=>{if(e.target.matches('[data-appearance]'))syncSceneTheme()});
scheme.addEventListener?.('change',syncSceneTheme);
if(typeof map.showModal==='function'){
  const opened=new WeakMap(),closeAtlas=map.querySelector('[data-close-atlas]');
  function open(dialog,opener){
    cancel();const y=scrollY;
    opened.set(dialog,{y,opener});
    dialog.showModal();jump(y);
    if(dialog===map){dialog.querySelector('.atlas-viewport').scrollTop=0;closeAtlas.focus({preventScroll:true})}
    const area=opener.dataset.area;
    if(area)requestAnimationFrame(()=>requestAnimationFrame(()=>{
      if(!dialog.open)return;
      const select=dialog.querySelector('[data-acx-select]');select.value=area;select.dispatchEvent(new Event('change'));
    }));
  }
  for(const el of all('[data-open-map]')){el.hidden=el===mapHit;el.addEventListener('click',()=>open(map,el))}
  for(const el of all('.about')){el.hidden=false;el.addEventListener('click',()=>open(credits,el))}
  for(const modal of [map,credits]){
    modal.addEventListener('close',()=>{
      const state=opened.get(modal);opened.delete(modal);if(!state)return;
      jump(state.y);paint();
      if(state.opener.getClientRects().length)state.opener.focus({preventScroll:true});
    });
    modal.addEventListener('click',e=>{
      if(e.target===modal){const b=modal.getBoundingClientRect();if(e.clientX<b.left||e.clientX>b.right||e.clientY<b.top||e.clientY>b.bottom)modal.close()}
    });
  }
  let closeTouch=null,closeFallback=0;
  const closeMap=()=>{
    clearTimeout(closeFallback);closeFallback=0;
    if(map.open)map.close()
  };
  closeAtlas.addEventListener('click',e=>{e.preventDefault();closeMap()});
  map.addEventListener('close',()=>{clearTimeout(closeFallback);closeFallback=0;closeTouch=null});
  map.addEventListener('pointerdown',e=>{
    if(!closeAtlas.contains(e.target)){clearTimeout(closeFallback);closeTouch=null}
  });
  // Touch pans can suppress the next synthesized click. For this one
  // button, opt out of the compatibility click before dismissing.
  closeAtlas.addEventListener('touchstart',e=>{
    closeTouch=null;
    if(e.touches.length!==1)return;
    const t=e.changedTouches[0];
    closeTouch={id:t.identifier,x:t.clientX,y:t.clientY,suppressed:e.cancelable};
    if(e.cancelable)e.preventDefault();
  },{passive:false});
  closeAtlas.addEventListener('touchcancel',()=>{closeTouch=null});
  closeAtlas.addEventListener('touchend',e=>{
    const start=closeTouch;closeTouch=null;
    if(!start)return;
    const t=Array.from(e.changedTouches).find(t=>t.identifier===start.id);
    if(!t||Math.hypot(t.clientX-start.x,t.clientY-start.y)>11||
      !closeAtlas.contains(document.elementFromPoint(t.clientX,t.clientY)))return;
    if(e.cancelable)e.preventDefault();
    if(start.suppressed||e.cancelable)requestAnimationFrame(closeMap);
    else closeFallback=setTimeout(closeMap,370);
  },{passive:false});
}
function openFare(){id('fares').open=true}
$('[data-fare-notes]').addEventListener('click',openFare);
if(location.hash==='#fares')openFare();
addEventListener('hashchange',()=>{
  const section=motionIds.indexOf(location.hash.slice(1));
  if(location.hash==='#fares')openFare();
  if(active&&section>=0){cancel();jump(section*stride);paint()}
});
const persons=all('[data-person]'),personArt=all('[data-person-art]'),personCopy=[
 'Drivers can accept nearby requests in the same app riders use. They collect the fare in cash at the last stop.',
 'Tricycle operators’ and drivers’ associations check membership and vehicle records before a driver can accept trips.',
 'City administrators can review driver documents and oversee dispatch in a separate console. This is a student pilot.'
];
function highlight(i){
  id('role-copy').textContent=personCopy[i];
  persons.forEach((p,k)=>{attr(p,'aria-pressed',String(i===k));attr(personArt[k],'aria-pressed',String(i===k));stills[k].toggleAttribute('data-lit',k===i)});
}
persons.forEach((p,i)=>p.addEventListener('click',()=>{cancel();highlight(i);sound(1)}));
personArt.forEach((p,i)=>p.addEventListener('click',()=>persons[i].click()));
$('.role-choices').hidden=false;highlight(0);
stills.forEach((canvas,i)=>{
  const image=new Image();image.onload=()=>canvas.getContext('2d')?.drawImage(image,0,0,840,704);
  image.src=journeyTurns.frames[[1,5,9][i]];
});
for(let i=0;i<24;i++){
  const rib=document.createElementNS('http://www.w3.org/2000/svg','ellipse');
  for(const [k,v] of Object.entries({cx:530,cy:470,rx:50+i*19,ry:47+i*21}))attr(rib,k,v);
  id('press-ribs').append(rib);
}
const route=id('js-sample-route'),meters=route.getTotalLength(),N=84;
function routeAt(u){const p=route.getPointAtLength(clip(u)*meters);return [p.x,p.y]}
const samples=Array.from({length:N+1},(_,i)=>routeAt(i/N));
const land=id('js-land').getBBox(),center=[land.x+land.width*.5,land.y+land.height*.5],fit=540/Math.max(land.width,land.height);
function project(p,z,mid){return [360+(p[0]-mid[0])*z,315+(p[1]-mid[1])*z]}
let clearance=null,lastRoad=null;
function dispatch(){
  const pos=project(routeAt(ridePos),zoomed,[542.45,346.72]);
  pose('dispatch',translate(...pos));
  const tracking=Number(id('dispatch').getAttribute('opacity'));
  alpha('a-point',1-tracking*(1-step(.01,.12,ridePos)));
  alpha('door',step(2.14,2.86,Math.max(0,scrollY/stride))*(1-.95*tracking*step(.944,.992,ridePos)));
  slider.value=Math.round(ridePos*100);attr(slider,'aria-valuetext',Math.round(ridePos*100)+'% of the example ride');
}
const atTerminal=t=>t>=3.98;
function drawArtwork(t){
  const start=step(.014,.54,t),sweep=step(.10,.56,t),local=step(.33,.94,t);
  const fare=step(1.12,1.87,t)*(1-step(2.10,2.85,t)),print=step(1.25,1.92,t)*(1-step(2.12,2.76,t));
  const ride=step(2.14,2.86,t),park=step(3.31,3.95,t);
  // Interpolate projected focus, not raw coordinates: an affine zoom
  // keeps the street on a single arc instead of overshooting at halfway.
  const k=lerp(fit,lerp(9.55,11.55,ride),local),mid=[542.45,346.72].map((v,i)=>v-(v-center[i])*fit*(1-local)/k);
  zoomed=k;
  pose('horizon',translate(-22*start,-14*start));pose('nearby',translate(-72*start,24*start));
  vehicle.style.transform='translate3d('+fmt(start*34)+'%,'+fmt(start*-32)+'%,0) rotate('+fmt(start*-8)+'deg) scale('+fmt(1-.73*start)+')';
  vehicle.style.opacity=(1-step(.05,.415,t)).toFixed(3);hint.style.opacity=String(1-step(.012,.16,t));
  const edge=lerp(810,-200,sweep);
  attr(id('into-map'),'d','M-4 '+fmt(edge+54)+' Q365 '+fmt(edge-185)+' 724 '+fmt(edge-28)+'V900H-4Z');
  pose('camera','translate(360,315) scale('+k.toFixed(4)+') translate('+(-mid[0]).toFixed(3)+','+(-mid[1]).toFixed(3)+')');
  const r=294+26*Math.sin(sweep*Math.PI)+19*Math.sin(fare*Math.PI);
  attr(id('iris-lens'),'r',fmt(r));attr(id('border'),'r',fmt(r));
  alpha('blue-fare',fare);
  pose('press-ribs',translate((1-fare)*235,(1-fare)*100)+' rotate('+fmt((1-print)*22)+' 360 315)');
  const depot=step(3.04,3.72,t);
  alpha('garage',step(3.04,3.59,t));attr(id('open-depot'),'y',fmt(650-depot*650));attr(id('open-depot'),'height',665);
  alpha('shed',step(3.27,3.71,t));pose('shed',translate(0,(1-park)*-75));
  fleet.style.opacity=String(step(3.4,3.88,t));fleet.style.transform='translateX('+fmt((1-park)*-34)+'%)';
  const depotActive=active&&atTerminal(t);
  if(fleet.inert===depotActive){fleet.inert=!depotActive;personArt.forEach(p=>p.disabled=!depotActive)}
  if(lastRoad!==clearance || !id('strand').dataset.built){
    const d='M'+samples.map((_,i)=>{
      const x=lerp(-2200,1670,i/N);
      let y=560+63*step(128,-480,x)-96*step(590,1300,x)+9*Math.sin(x*.006);
      if(clearance){const [right,bottom]=clearance;y=lerp(y,Math.max(y,bottom),step(right+302,right+15,x))}
      return fmt(x)+','+fmt(y);
    }).join('L');
    attr(id('strand'),'d',d);attr(id('stripe'),'d',d);id('strand').dataset.built='1';lastRoad=clearance;
  }
  // The illustrated highway is not the map route. The map uses the exact
  // unedited route geometry and shares the OSM camera and circular mask.
  alpha('route-strand',1-step(.075,.475,t));
  pose('route-strand',translate(-160*step(.03,.55,t),68*step(.12,.57,t)));
  attr(id('stripe'),'stroke-dashoffset',fmt(-140*t));
  attr(id('registered-track'),'stroke-width',(8.2/k).toFixed(4));
  alpha('registered-track',step(.39,.87,t));
  alpha('terminal-lane',step(3.19,3.86,t));
  pose('terminal-lane',translate(-45*(1-park),0));
  const markers=step(.68,.935,t)*(1-step(.013,.42,fare))*(1-step(3.01,3.46,t));
  alpha('map-script',markers);
  const a=project(samples[0],k,mid),b=project(samples[N],k,mid);
  for(const item of ['a-point','a-name'])pose(item,translate(...a));
  for(const item of ['b-point','b-name','door'])pose(item,translate(...b));
  alpha('a-name',1-ride);alpha('b-name',1-ride);alpha('door',ride);alpha('b-point',1-ride);
  pose('pansol-sign',translate(-45*(1-markers),-19));
  alpha('dispatch',step(2.60,2.96,t));dispatch();
  const hasRoute=active&&t>.14&&t<3.78,covered=fare>.995;
  note.hidden=!hasRoute;
  const title=covered?'Separate 2.4 km fare example':t>.66?'Pansol · Illustrative route':'Calamba City';
  if(id('map-scope').textContent!==title)id('map-scope').textContent=title;
  note.querySelector('a').hidden=covered;
  mapHit.hidden=!(active&&t>.8&&t<1.17&&map.showModal);
  paper.hidden=!active||print<.001;
  if(!paper.hidden){
    paper.style.transform='translate3d(0,'+fmt((1-print)*(t>2?-17:14))+'%,0) rotate('+fmt((1-print)*(t>2?5:-4))+'deg)';
    paper.style.clipPath=print>.995?'none':'inset('+fmt(t>2?112*(1-print):-23)+'% -37% '+fmt(t>2?-25:111*(1-print))+'% -37%)';
    id('receipt-instructions').style.opacity=String(step(.94,1,print));
  }
  attr(paper,'aria-hidden',String(print<.99));
  caption.hidden=!active||t<2.76||t>3.28;caption.style.opacity=String(step(2.76,2.98,t)*(1-step(3.02,3.28,t)));
  touchables.scene(t,print>.99);
  if(rideRaf&&(t<2.71||t>3.29))stopRide();
}
function label(t){
  const ix=Math.round(t),same=ix===shown;
  if(!same){
    if(shown>=0)sound(ix);
    hold.dataset.index=ix;
    for(let i=0;i<5;i++){
      const p=panels[i],here=i===ix;
      if(!here&&p.contains(document.activeElement))document.activeElement.blur();
      p.inert=!here;attr(p,'aria-hidden',String(!here));
      if(here)attr(nav[i],'aria-current','step');else nav[i].removeAttribute('aria-current');
      nav[i].classList.toggle('passed',i<ix);
    }
    shown=ix;
  }
  dock.style.setProperty('--p',String(t/4));
  const offset=t-ix,amt=step(.21,.5,Math.abs(offset));
  panels[ix].style.transform='translate3d(0,'+fmt(-Math.sign(offset)*14*amt)+'px,0)';
  panels[ix].style.opacity=String(1-.38*amt);
}
function paint(){
  scheduled=0;if(!active)return;
  root.classList.toggle('in-ride',scrollY<=stride*4+hold.offsetHeight+1);
  const t=clip(scrollY/stride,0,4);
  if(progress!==t){label(t);drawArtwork(t);progress=t}
  if(focusAfter>=0&&focusAfter===shown&&Math.abs(t-shown)<.015){
    const node=panels[shown].querySelector('h1,h2');node.tabIndex=-1;node.focus({preventScroll:true});focusAfter=-1;
  }
}
function requestDraw(){if(!scheduled)scheduled=requestAnimationFrame(paint)}
function measure(){
  const was=active,last=progress,arrival=snapTarget??nudgeBase,wasStory=was&&scrollY<stride*4+1;
  cancel();touchables.resetPaper();plate.style.width=plate.style.bottom='';
  root.style.setProperty('--head',$('.site-header').offsetHeight+'px');
  const tall=isTall.matches&&!wideShort.matches;
  active=!reduce.matches&&innerWidth>=300&&innerHeight>=(tall?550:wideShort.matches?360:526);
  root.classList.toggle('motion',active);
  for(const n of motionControls)n.hidden=!active;
  if(active){
    const h=stage.clientHeight,copy=$('.copy'),height=Math.max(...panels.map(el=>el.offsetHeight));
    if(tall){
      const bottom=innerWidth<382?33:27;
      const space=h-copy.offsetTop-height-14-bottom;
      if(space<151)active=false;
      else{
        const width=Math.min(stage.clientWidth*.96,space*720/650,510);
        plate.style.width=width+'px';
        plate.style.bottom=bottom+(space-width*650/720)*.42+'px';
      }
    }else if(height>h+3)active=false;
  }
  if(!active){
    root.classList.remove('motion','in-ride');
    for(const n of motionControls)n.hidden=true;
  }
  for(let i=1;i<5;i++){
    if(active){panels[i].id='panel-'+motionIds[i];anchors[i].id=motionIds[i]}
    else{anchors[i].removeAttribute('id');panels[i].id=motionIds[i]}
  }
  shown=-1;progress=-1;
  if(active){
    clearance=null;
    if(!tall){
      const box=plate.getBoundingClientRect(),s=720/box.width;
      const edge=stage.getBoundingClientRect().top+(stage.offsetHeight+Math.max(panels[0].offsetHeight,panels[1].offsetHeight))*.5;
      clearance=[($('.copy').getBoundingClientRect().right-box.left)*s,(edge-box.top+16)*s+21];
    }
    stride=(anchors[4].getBoundingClientRect().top-anchors[0].getBoundingClientRect().top)/4;
    if(first&&motionIds.includes(location.hash.slice(1)))jump(motionIds.indexOf(location.hash.slice(1))*stride);
    else if(first&&location.hash)id(location.hash.slice(1))?.scrollIntoView({behavior:'instant'});
    else if(wasStory)jump((arrival??last)*stride);
    paint();
  }else{
    for(const p of panels){p.inert=false;p.removeAttribute('aria-hidden');p.style.opacity=p.style.transform=''}
    drawArtwork(0);
    if(wasStory&&last>.55)panels[arrival??Math.round(last)].scrollIntoView({behavior:'instant'});
  }
  first=false;
}
function stopRide(){
  cancelAnimationFrame(rideRaf);rideRaf=0;tripBtn.firstChild.textContent='Play a trip ';tripBtn.querySelector('svg').style.display='';
}
function playSample(){
  const playing=!!rideRaf;cancel();
  if(playing)return;
  const now=performance.now();
  tripBtn.firstChild.textContent='Pause trip ';tripBtn.querySelector('svg').style.display='none';
  const from=ridePos>=.99||ridePos===.42?0:ridePos;
  function moveTrike(ts){
    ridePos=lerp(from,1,step(0,4200*(1-from),ts-now));dispatch();
    if(ridePos<1)rideRaf=requestAnimationFrame(moveTrike);else{stopRide();sound(4)}
  }
  ridePos=from;dispatch();
  rideRaf=requestAnimationFrame(moveTrike);
}
tripBtn.addEventListener('click',playSample);
slider.addEventListener('input',()=>{cancel();ridePos=slider.valueAsNumber/100;dispatch()});
const originalWatch=watch.innerHTML;
function filmUI(on){
  root.classList.toggle('rolling',on);
  const state=on?'Pause the ride':elapsed?'Resume the ride':'Play the ride';
  attr(roll,'aria-label',state);roll.title=state;
  if(on||elapsed)watch.textContent=state;else if(watch.innerHTML!==originalWatch)watch.innerHTML=originalWatch;
}
function stopFilm(keep=false){
  cancelAnimationFrame(rolling);rolling=0;
  if(!keep)elapsed=0;
  filmUI(false);
}
function cancel(){
  cancelAnimationFrame(move);move=0;clearTimeout(settleTimer);flushChapterInput();focusAfter=-1;
  if(rolling||elapsed)stopFilm();if(rideRaf)stopRide();
}
const shots=[[120,2720],[5920,7590],[10320,11900],[15570,17240]];
function toggleFilm(){
  if(!active)return;
  if(rolling){stopFilm(true);return}
  const resume=elapsed;cancel();elapsed=resume;
  const hasLead=!elapsed&&scrollY>2,lead=hasLead?Math.min(2100,800+scrollY/stride*340):0;
  const origin=scrollY,begin=performance.now()-elapsed+lead;
  if(!resume){sound(0);ridePos=0;highlight(0)}
  filmUI(true);
  function play(now){
    if(now<begin){jump(lerp(origin,0,step(0,lead,now-begin+lead)));paint();rolling=requestAnimationFrame(play);return}
    elapsed=now-begin;
    const t=shots.reduce((p,pair)=>p+step(...pair,elapsed),0);
    if(elapsed>10900&&elapsed<16100){
      ridePos=step(11800,15150,elapsed);dispatch();
    }
    if(elapsed>17700)highlightOnce(elapsed>18750?2:1);
    jump(t*stride);paint();
    if(elapsed<20000)rolling=requestAnimationFrame(play);
    else{stopFilm();ridePos=.42;dispatch()}
  }
  rolling=requestAnimationFrame(play);
}
function highlightOnce(i){if(persons[i].getAttribute('aria-pressed')!=='true')highlight(i)}
watch.addEventListener('click',toggleFilm);roll.addEventListener('click',toggleFilm);
/* A camera trip has a destination, independent of the pulse count or distance
   of a physical wheel fling. Page sections below the tour scroll normally. */
let wheelWave=null,nudgeBase=null,snapTarget=null,queuedDirection=0,swipe=null,touchEndTarget=null;
let pullState=null,pullRaf=0,pullTimer=0;
function flushChapterInput(){
  clearPull(true);wheelWave=null;nudgeBase=null;snapTarget=null;queuedDirection=0;touchEndTarget=null;
}
function glide(to,duration=900,arrive){
  const begin=performance.now(),from=scrollY,carry=Math.abs(pullState?.pos??0)>.027,offset=parseFloat(stage.style.translate.split(' ')[1])||0;
  clearPull(false);if(offset)stage.style.translate='0 '+offset+'px';clearTimeout(settleTimer);cancelAnimationFrame(move);
  function ease(now){
    const u=clip((now-begin)/duration),s=carry?1-Math.pow(1-u,1.94):(1-Math.cos(Math.PI*u))/2;
    if(offset){const decay=step(0,1,clip((now-begin)/192));stage.style.translate=decay>=1?'':'0 '+fmt(offset*(1-decay))+'px'}
    jump(lerp(from,to,s));paint();
    if(u<1)move=requestAnimationFrame(ease);
    else{move=0;arrive?.()}
  }
  move=requestAnimationFrame(ease);
}
function nextIndex(direction,distance,y=nudgeBase===null?scrollY:nudgeBase*stride){
  if(snapTarget!==null&&move)return clip(snapTarget+direction,0,4);
  const t=y/stride,at=Math.round(t);
  if(t>4.006)return direction<0&&y-stride*4<=distance+5?4:null;
  const target=Math.abs(t-at)<.012?at+direction:direction>0?Math.ceil(t):Math.floor(t);
  return target<0||target>4?null:target;
}
function startChapter(target){
  if(!active||isModal())return;
  if(rolling||elapsed)stopFilm();
  if(rideRaf)stopRide();
  focusAfter=-1;nudgeBase=null;snapTarget=target;touchEndTarget=null;
  const distance=Math.abs(scrollY/stride-target);
  glide(target*stride,clip(650+57*distance,650,860),()=>{
    snapTarget=null;
    if(queuedDirection){
      const d=queuedDirection;queuedDirection=0;
      const ix=target+d;
      if(ix>=0&&ix<=4)startChapter(ix);
    }
  });
}
function stepChapter(target,direction){
  if(snapTarget!==null&&move){
    // Accept at most one deliberate fresh gesture during the current glide.
    // A strong reverse supersedes an older queued forward step, not the active glide.
    if(target!==snapTarget)queuedDirection=direction;
  } else startChapter(target);
}
/* Elastic displacement and final camera location are separate state.
   A quiet wheel stroke or released finger springs to its starting stop. */
function clearPull(park){
  const p=pullState;
  cancelAnimationFrame(pullRaf);clearTimeout(pullTimer);
  pullRaf=0;pullTimer=0;pullState=null;nudgeBase=null;
  stage.style.translate='';
  if(park&&p&&active){jump(p.home*stride);paint()}
}
function showPull(p,value){
  p.pos=value;
  const t=clip(p.home+value,0,4),edge=value-(t-p.home);
  // Even an unchanged press plate has tactile movement on the first pixels.
  // Artwork and map annotations are translated together with their own stage.
  const shift=clip(-(value*68+edge*57),-29,29);
  stage.style.translate='0 '+fmt(shift)+'px';
  jump(t*stride);paint();
}
function followPull(p){
  if(pullRaf)return;
  let last=performance.now();
  function draw(ts){
    pullRaf=0;if(!active||p!==pullState||isModal())return;
    const dt=clip(ts-last,1,55);last=ts;
    const next=lerp(p.pos,p.goal,1-Math.exp(-dt/(p.mode==='finger'?14:28)));
    if(Math.abs(next-p.goal)<.001){showPull(p,p.goal);return}
    showPull(p,next);pullRaf=requestAnimationFrame(draw);
  }
  pullRaf=requestAnimationFrame(draw);
}
function openPull(home,mode){
  if(pullState?.home===home&&pullState.mode===mode){
    if(pullState.returning){
      cancelAnimationFrame(pullRaf);pullRaf=0;pullState.returning=false;
    }
    return pullState;
  }
  clearPull(false);
  nudgeBase=home;
  const shown=clip(scrollY/stride-home,-.43,.43);
  return pullState={home,mode,pos:shown,goal:shown,raw:0,returning:false};
}
function relaxPull(){
  const p=pullState;
  if(!p||p.returning)return;
  clearTimeout(pullTimer);pullTimer=0;cancelAnimationFrame(pullRaf);pullRaf=0;
  p.returning=true;
  const from=p.pos,start=performance.now();
  function returnFrame(now){
    pullRaf=0;if(p!==pullState)return;
    const u=clip((now-start)/405),end=8*Math.exp(-7);
    const remaining=((1+7*u)*Math.exp(-7*u)-end)/(1-end);
    showPull(p,u===1?0:from*remaining);
    if(u<1)pullRaf=requestAnimationFrame(returnFrame);
    else clearPull(false);
  }
  pullRaf=requestAnimationFrame(returnFrame);
}
function previewWheel(delta,y){
  if(pullState?.mode==='finger'||move&&snapTarget!==null)return delta;
  const p=openPull(Math.round(clip(y/stride,0,4)),'wheel');
  p.raw=clip(p.raw+delta,-370,370);
  p.goal=Math.sign(p.raw)*.64*Math.abs(p.raw)/(281+Math.abs(p.raw));
  followPull(p);
  clearTimeout(pullTimer);pullTimer=setTimeout(relaxPull,153);
  return p.raw;
}
// As soon as the terminal tabs are interactive, let the next downward input
// scroll the article. Even the final frames of autoplay can still call jump().
function leaveTerminal(delta,y){
  if(delta<=0||!atTerminal(y/stride))return false;
  if(move||rolling||elapsed||pullState||touchEndTarget!==null)cancel();
  wheelWave=null;
  if(y<4*stride-1)jump(4*stride);
  return true;
}
function wheel(e){
  if(!active||isModal()||e.ctrlKey||e.metaKey||e.shiftKey||e.defaultPrevented)return;
  const y=e.deltaY;
  if(!y||leaveTerminal(y,scrollY))return;
  // The article owns both directions. A crossing tick lands on Drivers
  // without arming a chapter or eating the next upward gesture.
  const distance=Math.abs(y)*(e.deltaMode===1?18:e.deltaMode===2?innerHeight:1);
  const end=4*stride;
  if(scrollY>end+1){
    wheelWave=null;
    if(scrollY-distance<end&&e.cancelable){e.preventDefault();jump(end)}
    return;
  }
  if(!e.cancelable)return;
  e.preventDefault();
  if(Math.abs(e.deltaX)>Math.abs(y)*1.2)return;
  const now=e.timeStamp,dir=Math.sign(y),prev=wheelWave;
  // Only coalesce the same gesture. A reversal must always be able to
  // interrupt a glide, and a long stream of small deltas must make progress.
  const reverse=prev&&prev.dir!==dir;
  if(rolling||elapsed||move&&snapTarget===null||reverse&&pullState)cancel();
  if(!wheelWave||reverse||now-prev.last>(prev.taken?170:500)||
     (prev.taken&&!move&&distance>=prev.mag&&distance>=2)){
    wheelWave={dir,total:0,taken:false};
  }
  const wave=wheelWave;
  wave.last=now;wave.mag=distance;
  if(wave.taken)return;
  wave.total+=distance;
  const target=nextIndex(dir,distance);
  if(target===null)return;
  if(wave.total<48){
    if(!move)previewWheel(y<0?-distance:distance,scrollY);
    return;
  }
  wave.taken=true;
  if(move&&reverse){
    queuedDirection=0;
    startChapter(target);
  }else stepChapter(target,dir);
}
window.addEventListener('wheel',wheel,{passive:false,capture:true});
window.addEventListener('scroll',()=>{
  if(active)requestDraw();
  if(touchEndTarget!==null){
    clearTimeout(settleTimer);settleTimer=setTimeout(finishNativeTouch,135);
  }
},{passive:true});
function finishNativeTouch(){
  if(touchEndTarget===null)return;
  const {target,dir}=touchEndTarget;
  touchEndTarget=null;if(active&&!isModal())stepChapter(target,dir);
}
window.addEventListener('touchstart',e=>{
  if(e.touches.length!==1){
    if(swipe?.pulled)relaxPull();
    swipe=null;return;
  }
  swipe=null;
  if(!active||isModal()||e.target.closest('input,select,[data-receipt-flick],[data-close-atlas]'))return;
  const p=e.touches[0],from=scrollY;
  if(from>stride*4+1)return;
  swipe={id:p.identifier,x:p.clientX,y:p.clientY,from,home:Math.round(clip(from/stride,0,4)),net:0,
    pulled:false,spin:!!e.target.closest('[data-trike-spin]'),native:null};
},{passive:true,capture:true});
window.addEventListener('touchmove',e=>{
  if(!swipe||isModal())return;
  if(e.touches.length!==1){if(swipe.pulled)relaxPull();swipe=null;return}
  const p=e.touches[0];if(p.identifier!==swipe.id)return;
  const dy=swipe.y-p.clientY,dx=p.clientX-swipe.x;
  const ax=Math.abs(dx),ay=Math.abs(dy);
  if(!swipe.pulled){
    if(ax>9&&ax>ay*(swipe.spin?.76:1.18)){swipe=null;return}
    if(ay<5||ay<ax*(swipe.spin?1.38:1.04))return;
    const dir=Math.sign(dy);
    if(leaveTerminal(dir,swipe.from)){swipe=null;return}
    const ix=nextIndex(dir,ay,swipe.from);
    if(ix===null)return;
    if(!e.cancelable){
      swipe.native={target:ix,dir};swipe.net=dy;
      if(rolling||elapsed)stopFilm();
      return;
    }
    cancel();swipe.pulled=true;
  }
  if(e.cancelable)e.preventDefault();
  swipe.net=dy;
  const view=openPull(swipe.home,'finger');
  view.raw=dy;
  view.goal=clip(dy*.92/(stride+Math.abs(dy)*1.43),-.435,.435);
  followPull(view);
},{passive:false,capture:true});
for(const name of ['touchend','touchcancel'])window.addEventListener(name,()=>{
  const completed=swipe;swipe=null;
  if(!completed)return;
  const need=clip(stride*.1,55,80);
  const dir=Math.sign(completed.net),destination=completed.home+dir;
  const advance=name==='touchend'&&Math.abs(completed.net)>=need&&destination>=0&&destination<=4;
  if(completed.pulled){
    if(advance)startChapter(destination);
    else relaxPull();
  }else if(completed.native){
    touchEndTarget=advance?completed.native:{target:completed.home,dir};
    clearTimeout(settleTimer);settleTimer=setTimeout(finishNativeTouch,147);
  }
},{passive:true,capture:true});
window.addEventListener('pointerdown',e=>{
  if(isModal()||e.pointerType==='touch'||e.target.closest('#watch,#roll,#volume,[data-run-ride],[data-appearance]'))return;
  // A bare click does not annul a committed camera move. Native form
  // controls and clickable objects retain their existing handlers.
  if(rolling||elapsed)stopFilm();
},{passive:true,capture:true});
document.addEventListener('keydown',e=>{
  if(isModal()||e.defaultPrevented||e.ctrlKey||e.altKey||e.metaKey)return;
  const i=nav.indexOf(e.target);
  if(i>=0&&['Home','End','ArrowLeft','ArrowRight'].includes(e.key)){
    e.preventDefault();
    const k={Home:0,End:4,ArrowLeft:Math.max(i-1,0),ArrowRight:Math.min(i+1,4)}[e.key];
    nav[k].focus({preventScroll:true});nav[k].click();return;
  }
  if(e.key==='Escape'){
    if(touchables.resetPaper())e.preventDefault();
    else if(rolling)stopFilm(true);
    return;
  }
  if(e.target.closest('input,select,textarea,[role=slider],[contenteditable]'))return;
  if(e.key==='Home'||e.key==='End'){cancel();return}
  if(!active||e.target.closest('a,button,summary')&&e.key===' ')return;
  const dir={ArrowDown:1,PageDown:1,ArrowUp:-1,PageUp:-1,' ':e.shiftKey?-1:1}[e.key];
  if(!dir||leaveTerminal(dir,scrollY))return;
  const ix=nextIndex(dir,e.key.startsWith('Page')||e.key===' '?innerHeight:36);
  if(ix!==null){e.preventDefault();if(!e.repeat)stepChapter(ix,dir)}
});
document.addEventListener('click',e=>{
  const a=e.target.closest('a[href^="#"]');
  if(!a||e.ctrlKey||e.metaKey||e.shiftKey||e.altKey||e.defaultPrevented)return;
  cancel();if(!active)return;
  const ix=motionIds.indexOf(a.hash.slice(1));if(ix<0)return;
  const diff=Math.abs(scrollY/stride-ix);
  if(e.detail===0&&!a.closest('.stops'))focusAfter=ix;
  if(scrollY>4.05*stride||diff<.009)return;
  try{if(location.hash!==a.hash)history.pushState(null,'',a.hash)}catch{return}
  e.preventDefault();glide(ix*stride,Math.min(2260,695+diff*390));
});
document.addEventListener('visibilitychange',()=>{if(document.hidden){if(rolling)stopFilm(true);else if(!elapsed)cancel()}});
window.addEventListener('popstate',cancel);
let resize=0;
function reflow(){cancelAnimationFrame(resize);resize=requestAnimationFrame(measure)}
window.addEventListener('resize',reflow,{passive:true});
reduce.addEventListener?.('change',reflow);
measure();document.fonts?.ready.then(()=>{if(!rolling)measure()});
if(active&&scrollY<1&&!location.hash&&vehicle.animate){
  const start=vehicle.querySelector('img');
  const intro=[
    start.animate([{transform:'translate3d(-25%,4%,0) rotate(-3deg) scale(.91)'},{offset:.68,transform:'translate3d(1%,0,0) rotate(1deg)'},{transform:'none'}],{duration:1050,easing:'cubic-bezier(.24,.65,.31,1)'}),
    id('stripe').animate([{strokeDashoffset:185},{strokeDashoffset:0}],{duration:1170,easing:'ease-out'}),
    $('.first .intro').animate([{transform:'translateY(12px)',opacity:.36},{transform:'none',opacity:1}],{duration:710,easing:'ease-out'})
  ];
  const end=()=>intro.forEach(a=>a.cancel());
  for(const event of ['scroll','pointerdown','keydown'])window.addEventListener(event,end,{once:true,passive:true});
}
})();
