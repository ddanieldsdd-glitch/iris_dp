// Montaje por pasos: un top light (truss cuadrado, focos, cables, motores,
// faldón y tela) que se monta en el suelo y se sube, para explicarlo al
// equipo. Se dibuja dentro del visor (viewer.js), en vacío o en un set.
//
// Dart → JS: irisRig.load(montaje), irisRig.go(paso, t), irisRig.play(bool),
//            irisRig.still(paso, ancho, alto).
// JS → Dart: {type: 'rigReady'} al cargar (el `ready` del visor sale antes
//            que este archivo) y {type: 'rig', step, t, playing}.
//
// El montaje entero sale de un estado (altura, focos puestos, cable…). Cada
// paso lleva ese estado a otro, así que se puede ir a cualquiera sin pasar
// por los anteriores, y cambiar su orden.
'use strict';

(function () {
  if (!window.iris || !window.iris.kit) return;
  const K = window.iris.kit;
  const { clamp, lerp } = K;
  const ease = (t) => (t < 0.5 ? 2 * t * t : 1 - Math.pow(-2 * t + 2, 2) / 2);
  // El tramo de un elemento dentro de un avance común, con algo de solape.
  const part = (p, i, n, overlap) => {
    const w = 1 / (1 + (n - 1) * (1 - overlap));
    return clamp((p - i * w * (1 - overlap)) / w, 0, 1);
  };

  const TRUSS = 0.29;
  const std = (color, o) => new THREE.MeshStandardMaterial(Object.assign({ color, roughness: 0.7 }, o));
  const mats = {
    dark: std(0x2a2d31), black: std(0x0c0c0e, { roughness: 0.95, side: THREE.DoubleSide }),
    clamp: std(0xe8963f, { metalness: 0.3, roughness: 0.5 }), motor: std(0xd9b23c),
    power: std(0xff7a1a), dmx: std(0x2f8cff), sling: std(0x49c07a), steel: std(0xd7dbdf, { roughness: 0.45 }),
    // Más claros que los del visor: aquí el truss es lo que se explica.
    truss: std(0xe3e6e9, { roughness: 0.5 }),
    chain: new THREE.LineBasicMaterial({ color: 0x9aa2a9 }), line: new THREE.LineBasicMaterial({ color: 0xd8dde2 }),
    skin: std(0xc9a184), vest: std(0x3f6ea8), trousers: std(0x2d3138),
  };

  let rig = null;

  const START = { fix: 0, power: 0, dmx: 0, on: 0, hoist: 0, skirt: 0, cloth: 0 };
  const EFFECT = {
    lower: (s) => ({ h: s.low }), fixtures: () => ({ fix: 1 }),
    power: () => ({ power: 1 }), dmx: () => ({ dmx: 1 }), test: () => ({ on: 1 }),
    hoists: () => ({ hoist: 1 }), lift: (s) => ({ h: s.lift }), skirt: () => ({ skirt: 1 }),
    cloth: () => ({ cloth: 1 }), raise: (s) => ({ h: s.high }), note: () => ({}),
  };

  // El estado al empezar y al acabar el paso i.
  function span(i) {
    let from = Object.assign({ h: rig.spec.high }, START), to = from;
    for (let k = 0; k <= i && k < rig.spec.steps.length; k++) {
      from = to;
      to = Object.assign({}, from, (EFFECT[rig.spec.steps[k].kind] || EFFECT.note)(rig.spec));
    }
    return { from, to };
  }

  const tube = (pts, r, mat) => {
    const curve = new THREE.CurvePath();
    for (let i = 1; i < pts.length; i++) if (pts[i].distanceTo(pts[i - 1]) > 0.001) curve.add(new THREE.LineCurve3(pts[i - 1], pts[i]));
    const m = new THREE.Mesh(new THREE.TubeGeometry(curve, Math.max(8, pts.length * 14), r, 6), mat);
    m.userData.count = m.geometry.index.count;
    return m;
  };
  // Enseña solo el principio de un cable.
  const reveal = (m, p) => {
    m.visible = p > 0.001;
    m.geometry.setDrawRange(0, Math.floor((m.userData.count * p) / 36) * 36);
  };
  const boxMesh = (w, h, d, mat, x, y, z) => {
    const m = new THREE.Mesh(new THREE.BoxGeometry(w, h, d), mat);
    m.position.set(x, y, z);
    return m;
  };

  function person(x, z, look) {
    const g = new THREE.Group();
    const body = new THREE.Mesh(new THREE.CapsuleGeometry(0.19, 0.42, 4, 12), mats.vest);
    body.position.y = 1.17;
    const head = new THREE.Mesh(new THREE.SphereGeometry(0.115, 16, 12), mats.skin);
    head.position.y = 1.65;
    const helmet = new THREE.Mesh(new THREE.SphereGeometry(0.135, 16, 8, 0, Math.PI * 2, 0, Math.PI / 2), mats.clamp);
    helmet.position.y = 1.68;
    g.add(body, head, helmet);
    for (const s of [-1, 1]) {
      const leg = new THREE.Mesh(new THREE.CapsuleGeometry(0.075, 0.66, 4, 8), mats.trousers);
      leg.position.set(s * 0.1, 0.42, 0);
      const arm = new THREE.Mesh(new THREE.CapsuleGeometry(0.05, 0.5, 4, 8), mats.vest);
      arm.position.set(s * 0.26, 1.15, 0);
      arm.rotation.z = s * 0.14;
      g.add(leg, arm);
    }
    g.position.set(x, 0, z);
    g.rotation.y = look;
    return g;
  }

  // Un foco colgado: pitocho, lira y cabeza mirando abajo. El origen es el
  // punto del truss del que cuelga.
  function lamp(f, glow) {
    const g = new THREE.Group();
    const w = f.w || 0.65, d = f.d || 0.32;
    const spigot = new THREE.Mesh(new THREE.CylinderGeometry(0.014, 0.014, 0.12, 10), mats.steel);
    spigot.position.y = -0.11;
    g.add(spigot);
    if (f.kind === 'tube') {
      const t = new THREE.Mesh(new THREE.CylinderGeometry(0.022, 0.022, w, 12), glow);
      t.rotation.z = Math.PI / 2;
      t.position.y = -0.22;
      g.add(t, boxMesh(w * 0.5, 0.02, 0.02, mats.dark, 0, -0.18, 0));
      return g;
    }
    g.add(boxMesh(w + 0.06, 0.025, 0.04, mats.dark, 0, -0.18, 0));
    for (const s of [-1, 1]) g.add(boxMesh(0.02, 0.26, 0.04, mats.dark, s * (w / 2 + 0.03), -0.3, 0));
    if (f.kind === 'panel') {
      g.add(boxMesh(w, 0.12, d, mats.dark, 0, -0.42, 0));
      const face = new THREE.Mesh(new THREE.PlaneGeometry(w * 0.94, d * 0.9), glow);
      face.rotation.x = Math.PI / 2;
      face.position.y = -0.482;
      g.add(face);
    } else {
      const can = new THREE.Mesh(new THREE.CylinderGeometry(Math.min(w, 0.4) * 0.3, Math.min(w, 0.4) * 0.5, 0.32, 18), mats.dark);
      can.position.y = -0.46;
      const face = new THREE.Mesh(new THREE.CircleGeometry(Math.min(w, 0.4) * 0.46, 20), glow);
      face.rotation.x = Math.PI / 2;
      face.position.y = -0.622;
      g.add(can, face);
    }
    return g;
  }

  // El big ben: la grapa naranja alrededor del tubo.
  function bigBen() {
    const g = new THREE.Group();
    const ring = new THREE.Mesh(new THREE.TorusGeometry(0.045, 0.018, 8, 18), mats.clamp);
    ring.rotation.y = Math.PI / 2;
    const barrel = new THREE.Mesh(new THREE.CylinderGeometry(0.024, 0.024, 0.07, 12), mats.clamp);
    barrel.position.y = -0.075;
    g.add(ring, barrel);
    return g;
  }

  function hoist() {
    const g = new THREE.Group();
    g.add(boxMesh(0.26, 0.4, 0.22, mats.motor, 0, 0.3, 0), boxMesh(0.28, 0.1, 0.24, mats.dark, 0, 0.3, 0));
    const hook = new THREE.Mesh(new THREE.TorusGeometry(0.05, 0.014, 8, 14, Math.PI * 1.5), mats.steel);
    hook.position.y = 0.05;
    g.add(hook);
    return g;
  }

  // Tela con caída: ondas suaves. El origen es su borde de arriba.
  function pleated(w, h) {
    const geo = new THREE.PlaneGeometry(w, h, Math.round(w * 14), 1);
    geo.translate(0, -h / 2, 0);
    const p = geo.attributes.position;
    for (let i = 0; i < p.count; i++) p.setZ(i, 0.03 * Math.sin(p.getX(i) * 17) * (p.getY(i) < -0.01 ? 1 : 0.35));
    geo.computeVertexNormals();
    return new THREE.Mesh(geo, mats.black);
  }

  function pool(size) {
    // Con números y no en un lienzo: WebKit le mete ruido de color.
    const n = 128, data = new Uint8Array(n * n * 4);
    for (let i = 0; i < n * n; i++) {
      const r = Math.hypot((i % n) - n / 2 + 0.5, Math.floor(i / n) - n / 2 + 0.5) / (n / 2);
      const v = 255 * ease(clamp(1 - r, 0, 1));
      data.set([v, v, v, 255], i * 4);
    }
    const map = new THREE.DataTexture(data, n, n);
    map.magFilter = map.minFilter = THREE.LinearFilter;
    map.needsUpdate = true;
    const m = new THREE.Mesh(
      new THREE.PlaneGeometry(size, size),
      new THREE.MeshBasicMaterial({ map, transparent: true, opacity: 0, blending: THREE.AdditiveBlending, depthWrite: false, polygonOffset: true, polygonOffsetFactor: -4, polygonOffsetUnits: -4 }),
    );
    m.rotation.x = -Math.PI / 2;
    m.position.y = 0.05;
    return m;
  }

  // La altura del truss, escrita junto a una esquina.
  function tag() {
    const c = document.createElement('canvas');
    c.width = 256; c.height = 80;
    const tx = new THREE.CanvasTexture(c);
    const s = new THREE.Sprite(new THREE.SpriteMaterial({ map: tx, depthTest: false, transparent: true }));
    s.scale.set(1.28, 0.4, 1);
    s.renderOrder = 10;
    s.userData.write = (text) => {
      if (s.userData.text === text) return;
      s.userData.text = text;
      const x = c.getContext('2d');
      x.clearRect(0, 0, 256, 80);
      x.fillStyle = 'rgba(16,19,23,.82)';
      x.beginPath();
      x.roundRect(4, 8, 248, 64, 18);
      x.fill();
      x.fillStyle = '#fff';
      x.font = '600 40px -apple-system, system-ui, sans-serif';
      x.textAlign = 'center';
      x.textBaseline = 'middle';
      x.fillText(text, 128, 42);
      tx.needsUpdate = true;
    };
    return s;
  }

  function clear() {
    if (!rig) return;
    const shared = new Set(Object.values(mats).concat(K.trussMaterials));
    rig.G.traverse((o) => {
      if (o.geometry) o.geometry.dispose();
      if (o.material && !shared.has(o.material)) {
        if (o.material.map) o.material.map.dispose();
        o.material.dispose();
      }
    });
    K.scene.remove(rig.G);
    rig = null;
  }

  // Dónde va cada foco: en filas, repartidos, con las filas centradas.
  function places(n, size) {
    const rows = n <= 3 ? 1 : n <= 10 ? 2 : n <= 18 ? 3 : 4;
    const out = [], zs = [];
    let left = n;
    for (let r = 0; r < rows; r++) {
      const z = (size * (r + 1)) / (rows + 1) - size / 2;
      const k = Math.ceil(left / (rows - r));
      left -= k;
      zs.push(z);
      for (let i = 0; i < k; i++) out.push({ x: (size * (i + 1)) / (k + 1) - size / 2, z, row: r });
    }
    return { out, zs };
  }

  // Con [fresh], otro set: la cámara vuelve a encuadrar el montaje.
  function load(spec, fresh) {
    const keep = rig ? { step: rig.step, t: rig.t } : null;
    clear();
    const S = spec.size, half = S / 2;
    const G = new THREE.Group(), T = new THREE.Group();
    const c = K.center();
    G.position.set(c.x + (spec.at ? spec.at[0] : 0), spec.z0 || 0, c.z - (spec.at ? spec.at[1] : 0));
    G.rotation.y = ((spec.rotDeg || 0) * Math.PI) / 180;
    G.add(T);
    K.scene.add(G);

    const { out: spots, zs } = places(spec.fixtures.length, S);
    // trussOf trabaja en planta (x, y hacia el fondo) y alza con su altura.
    const bar = (ax, az, bx, bz) => {
      const g = K.trussOf([ax, -az], [bx, -bz], 0, 'square', TRUSS, false, null);
      g.traverse((o) => { if (o.isMesh) o.material = mats.truss; else if (o.isLineSegments) o.material = mats.line; });
      T.add(g);
    };
    bar(-half, -half, half, -half);
    bar(-half, half, half, half);
    bar(-half, -half, -half, half);
    bar(half, -half, half, half);
    for (const z of zs) bar(-half, z, half, z);

    // Focos: salen de un montón, junto al truss, y se cuelgan uno a uno.
    const glow = new THREE.MeshBasicMaterial({ color: 0x3a3d40 });
    const lamps = spec.fixtures.map((f, i) => {
      const s = spots[i];
      const at = new THREE.Vector3(s.x, 0, s.z + TRUSS / 2);
      const L = lamp(f, glow), B = bigBen();
      const col = i % 4, row = Math.floor(i / 4);
      const pile = new THREE.Vector3(half + 1.5 + row * 0.8, 0, -half * 0.6 + col * 0.95);
      B.position.copy(at);
      const sling = new THREE.Mesh(new THREE.TorusGeometry(0.11, 0.008, 6, 20), mats.sling);
      sling.scale.y = 1.35;
      sling.position.set(at.x + 0.14, at.y - 0.07, at.z);
      T.add(L, B, sling);
      return { L, B, sling, at, pile };
    });

    // Cables: corriente en naranja y DMX en azul. Entran por una esquina.
    const corner = new THREE.Vector3(-half, TRUSS + 0.03, -half);
    const floorPower = new THREE.Vector3(-half - 1.1, 0.35, -half + 0.2);
    const floorDmx = new THREE.Vector3(-half - 1.2, 0.78, -half - 1.3);
    const powerRuns = zs.map((z, r) => {
      const own = spots.filter((s) => s.row === r);
      const lastX = Math.max(...own.map((s) => s.x));
      const y = TRUSS + 0.03 + r * 0.03;
      return tube([corner.clone().setY(y), new THREE.Vector3(-half, y, z), new THREE.Vector3(lastX, y, z)], 0.016, mats.power);
    });
    const powerDrops = spots.map((s) => tube([
      new THREE.Vector3(s.x + 0.1, TRUSS + 0.03, s.z), new THREE.Vector3(s.x + 0.1, -0.2, s.z + 0.2), new THREE.Vector3(s.x + 0.06, -0.4, s.z + TRUSS / 2),
    ], 0.011, mats.power));
    // El DMX va en cadena, de foco a foco, con las filas en zigzag.
    const chainSpots = [...zs.keys()].flatMap((r, k) => {
      const own = spots.filter((s) => s.row === r);
      return k % 2 ? own.reverse() : own;
    });
    const dmxPts = [corner.clone().add(new THREE.Vector3(0.08, 0.02, 0))];
    for (const s of chainSpots) {
      const prev = dmxPts[dmxPts.length - 1];
      if (Math.abs(prev.z - s.z) > 0.3) dmxPts.push(new THREE.Vector3(prev.x, TRUSS + 0.06, s.z - 0.1));
      dmxPts.push(new THREE.Vector3(s.x - 0.1, TRUSS + 0.06, s.z - 0.1), new THREE.Vector3(s.x - 0.1, -0.38, s.z + 0.1), new THREE.Vector3(s.x - 0.02, TRUSS + 0.06, s.z - 0.1));
    }
    const dmxRun = tube(dmxPts, 0.009, mats.dmx);
    T.add(...powerRuns, ...powerDrops, dmxRun);

    // En el suelo: el cuadro de corriente y la mesa.
    const distro = new THREE.Group();
    distro.add(boxMesh(0.5, 0.6, 0.35, mats.dark, 0, 0.3, 0), boxMesh(0.4, 0.16, 0.02, mats.power, 0, 0.42, 0.18));
    distro.position.set(floorPower.x, 0, floorPower.z);
    const desk = new THREE.Group();
    desk.add(boxMesh(0.9, 0.05, 0.45, mats.dark, 0, 0.72, 0), boxMesh(0.55, 0.06, 0.3, mats.dmx, 0, 0.775, 0));
    for (const sx of [-1, 1]) for (const sz of [-1, 1]) desk.add(boxMesh(0.03, 0.7, 0.03, mats.steel, sx * 0.42, 0.35, sz * 0.2));
    desk.position.set(floorDmx.x, 0, floorDmx.z);
    desk.rotation.y = Math.PI / 2;
    G.add(distro, desk);

    // Abajo, el truss descansa en cuatro cajas hasta que lo cogen los motores.
    const rests = [[-1, -1], [1, -1], [1, 1], [-1, 1]].map(([x, z]) => boxMesh(0.5, spec.low, 0.5, mats.dark, x * half, spec.low / 2, z * half));
    G.add(...rests);

    // Puntos de cuelgue arriba, cadenas y motores en las esquinas.
    const anchorY = spec.high + 1.6;
    const corners = [[-1, -1], [1, -1], [1, 1], [-1, 1]].map(([x, z]) => {
      const P = new THREE.Vector3(x * half, 0, z * half);
      const anchor = boxMesh(0.24, 0.08, 0.24, mats.dark, P.x, anchorY, P.z);
      const line = new THREE.Line(new THREE.BufferGeometry().setFromPoints([P.clone(), P.clone().setY(anchorY)]), mats.chain);
      const chain = new THREE.Mesh(new THREE.CylinderGeometry(0.012, 0.012, 1, 6), mats.steel);
      const motor = hoist();
      G.add(anchor, line, chain, motor);
      return { P, line, chain, motor };
    });

    // El faldón: cuatro telas negras por fuera, del truss a la tela.
    const skirtMat = mats.black.clone();
    const drop = spec.clothDrop, skirtH = drop + 0.25;
    const skirts = [[0, half + 0.05, 0], [half + 0.05, 0, Math.PI / 2], [0, -half - 0.05, Math.PI], [-half - 0.05, 0, -Math.PI / 2]].map(([x, z, ry]) => {
      const m = pleated(S + 0.2, skirtH);
      m.material = skirtMat;
      m.position.set(x, TRUSS * 0.6, z);
      m.rotation.y = ry;
      T.add(m);
      return m;
    });

    // La tela en su palio, debajo de los focos, atada al truss.
    const palio = new THREE.Group();
    const r = 0.02;
    for (const s of [-1, 1]) {
      const a = new THREE.Mesh(new THREE.CylinderGeometry(r, r, S, 8), mats.steel);
      a.rotation.z = Math.PI / 2;
      a.position.z = s * half;
      const b = new THREE.Mesh(new THREE.CylinderGeometry(r, r, S, 8), mats.steel);
      b.rotation.x = Math.PI / 2;
      b.position.x = s * half;
      palio.add(a, b);
    }
    const clothMat = std(0xf2f2ee, { side: THREE.DoubleSide, transparent: true, opacity: 0.86, emissive: 0xffffff, emissiveIntensity: 0, roughness: 1 });
    const clothGeo = new THREE.PlaneGeometry(S, S, 1, 1);
    clothGeo.rotateX(-Math.PI / 2);
    clothGeo.translate(half, 0, 0);
    const cloth = new THREE.Mesh(clothGeo, clothMat);
    cloth.position.x = -half;
    palio.add(cloth);
    const ties = [];
    for (let i = 0; i <= 4; i++) {
      const k = -half + (S * i) / 4;
      for (const [x, z] of [[k, -half], [k, half], [-half, k], [half, k]]) ties.push(new THREE.Vector3(x, 0, z), new THREE.Vector3(x, drop, z));
    }
    const tieLines = new THREE.LineSegments(new THREE.BufferGeometry().setFromPoints(ties), mats.line);
    palio.add(tieLines);
    T.add(palio);

    const light = pool(S * 1.9);
    G.add(light);
    const label = tag();
    G.add(label);

    // Para la escala; siempre fuera de lo que se sube.
    G.add(person(-half - 1.1, half * 0.45, Math.PI / 2), person(half + 0.95, half + 0.5, -Math.PI * 0.75), person(floorDmx.x - 0.6, floorDmx.z, Math.PI / 2));

    rig = { spec, G, T, lamps, glow, powerRuns, powerDrops, dmxRun, corners, skirts, skirtMat, palio, rests, cloth, clothMat, tieLines, light, label, corner, floorPower, floorDmx, anchorY, drop, half, trunks: [], step: 0, t: 0, playing: false, hold: 0, last: 0, follow: true };
    K.msg.style.display = 'none';
    go(keep ? Math.min(keep.step, spec.steps.length - 1) : 0, keep ? keep.t : 0, fresh || !keep);
  }

  // El tramo de cable del suelo al truss: se rehace al cambiar de altura.
  function trunks(h) {
    if (rig.trunkH === h) return;
    rig.trunkH = h;
    for (const m of rig.trunks) { rig.G.remove(m); m.geometry.dispose(); }
    const top = rig.corner.clone().setY(h + rig.corner.y);
    rig.trunks = [[rig.floorPower, mats.power, 0.024], [rig.floorDmx, mats.dmx, 0.013]].map(([from, mat, r]) => {
      const mid = from.clone().lerp(top, 0.5);
      mid.x = lerp(from.x, top.x, 0.75);
      mid.z = lerp(from.z, top.z, 0.75);
      mid.y = Math.max(0.12, h * 0.3);
      const curve = new THREE.QuadraticBezierCurve3(from, mid, top);
      const m = new THREE.Mesh(new THREE.TubeGeometry(curve, 24, r, 6), mat);
      m.userData.count = m.geometry.index.count;
      rig.G.add(m);
      return m;
    });
  }

  function apply(s) {
    const { T, lamps } = rig;
    T.position.y = s.h;
    const n = lamps.length;
    lamps.forEach((l, i) => {
      const p = part(s.fix, i, n, 0.35);
      // Primero el big ben en el tubo y después el foco en su barril.
      const b = ease(clamp(p / 0.3, 0, 1)), f = ease(clamp((p - 0.3) / 0.7, 0, 1));
      l.B.visible = p > 0;
      l.B.position.y = l.at.y + (1 - b) * 0.5;
      l.L.position.set(lerp(l.pile.x, l.at.x, f), lerp(0.62 - s.h, l.at.y, f) + Math.sin(f * Math.PI) * 0.35 * (1 - f), lerp(l.pile.z, l.at.z, f));
      // Y el cable de seguridad, antes de pasar al siguiente.
      const sl = clamp((p - 0.85) / 0.15, 0, 1);
      l.sling.visible = sl > 0.01;
      l.sling.scale.set(sl, sl * 1.35, sl);
    });

    trunks(s.h);
    reveal(rig.trunks[0], clamp(s.power / 0.3, 0, 1));
    rig.powerRuns.forEach((m) => reveal(m, clamp((s.power - 0.3) / 0.45, 0, 1)));
    rig.powerDrops.forEach((m, i) => reveal(m, part(clamp((s.power - 0.7) / 0.3, 0, 1), i, n, 0.5)));
    reveal(rig.trunks[1], clamp(s.dmx / 0.25, 0, 1));
    reveal(rig.dmxRun, clamp((s.dmx - 0.25) / 0.75, 0, 1));

    rig.corners.forEach((c, i) => {
      const p = ease(part(s.hoist, i, 4, 0.2));
      const top = s.h + TRUSS;
      const pos = c.line.geometry.attributes.position;
      pos.setY(0, top);
      pos.needsUpdate = true;
      // Lo que lo bajó se suelta cuando ya está apoyado.
      c.line.visible = p <= 0 && s.h > rig.spec.low + 0.02;
      c.motor.visible = c.chain.visible = p > 0;
      c.motor.position.set(c.P.x, lerp(Math.min(rig.anchorY - 0.7, top + 2), top, p), c.P.z);
      const low = c.motor.position.y + 0.5;
      c.chain.scale.y = Math.max(0.01, rig.anchorY - low);
      c.chain.position.set(c.P.x, (rig.anchorY + low) / 2, c.P.z);
    });

    rig.rests.forEach((m) => { m.visible = Math.abs(s.h - rig.spec.low) < 0.02; });

    rig.skirts.forEach((m, i) => {
      const p = ease(part(s.skirt, i, 4, 0.3));
      m.visible = p > 0.001;
      m.scale.y = Math.max(0.001, p);
    });

    // Mientras se pone la tela, el faldón se transparenta para verla entrar.
    const seeThrough = (rig.spec.steps[rig.step] || {}).kind === 'cloth';
    rig.skirtMat.transparent = seeThrough;
    rig.skirtMat.opacity = seeThrough ? 0.22 : 1;
    rig.skirtMat.depthWrite = !seeThrough;

    // Primero llega el palio y luego se tiende la tela.
    const up = ease(clamp(s.cloth / 0.35, 0, 1)), spread = ease(clamp((s.cloth - 0.35) / 0.65, 0, 1));
    rig.palio.visible = s.cloth > 0;
    const floorY = 0.05 - s.h;
    rig.palio.position.y = lerp(Math.min(floorY, -rig.drop), -rig.drop, up);
    rig.tieLines.visible = up >= 1;
    rig.cloth.visible = spread > 0.001;
    rig.cloth.scale.x = Math.max(0.001, spread);

    const on = clamp(s.on, 0, 1);
    rig.glow.color.setRGB(lerp(0.23, 1, on), lerp(0.24, 0.99, on), lerp(0.25, 0.95, on));
    rig.clothMat.emissiveIntensity = 0.75 * on;
    rig.light.material.opacity = on * clamp(s.h / 2, 0.8, 1) * 0.34;

    rig.label.position.set(rig.half, s.h + 0.75, -rig.half);
    rig.label.userData.write(`${s.h.toFixed(1).replace('.', ',')} m`);
  }

  // Cada paso, desde donde mejor se ve: de cerca lo que se monta en el truss
  // y de lejos lo que sube o baja.
  function shot(i, aspect) {
    const { from, to } = span(i);
    const kind = (rig.spec.steps[i] || {}).kind;
    const S = rig.spec.size;
    const moving = from.h !== to.h;
    const high = Math.max(from.h, to.h) + (moving || kind === 'hoists' ? 1.2 : 0.5);
    const close = ['fixtures', 'power', 'dmx', 'test'].includes(kind);
    const target = new THREE.Vector3(0, moving ? high * 0.45 : to.h * (close ? 0.8 : 0.6), 0);
    const tilt = close ? 0.5 : kind === 'cloth' ? 0.42 : kind === 'skirt' ? 0.16 : kind === 'raise' ? 0 : 0.24;
    const turn = kind === 'hoists' || moving ? 0.6 : 0.72;
    const wide = S * (close ? 1.45 : 1.75) + (moving ? 1 : 0);
    const tan = Math.tan((K.camera().fov * Math.PI) / 360);
    const dist = Math.max(wide / 2 / (tan * Math.max(aspect, 0.3)), (high * 0.75) / tan, S * 1.1) + S * 0.35;
    const dir = new THREE.Vector3(-Math.sin(turn) * Math.cos(tilt), Math.sin(tilt), Math.cos(turn) * Math.cos(tilt));
    const pos = target.clone().addScaledVector(dir, dist);
    pos.y = Math.max(pos.y, 0.5);
    return { pos: rig.G.localToWorld(pos), target: rig.G.localToWorld(target) };
  }

  function aim(i, instant) {
    const cam = K.camera();
    const to = shot(i, cam.aspect);
    rig.follow = true;
    if (instant) {
      cam.position.copy(to.pos);
      K.controls.target.copy(to.target);
      K.controls.update();
      rig.move = null;
      return;
    }
    rig.move = { from: cam.position.clone(), fromT: K.controls.target.clone(), to, at: 0 };
  }

  function draw() {
    const { from, to } = span(rig.step);
    const s = {};
    // Lo que se monta avanza parejo; lo que sube o baja, con arranque suave.
    for (const k of Object.keys(to)) s[k] = lerp(from[k], to[k], k === 'h' ? ease(rig.t) : rig.t);
    apply(s);
  }

  function tell() {
    K.post({ type: 'rig', step: rig.step, t: rig.t, playing: rig.playing });
  }

  function go(i, t, instant) {
    K.touch();
    if (!rig || !rig.spec.steps.length) return;
    const was = rig.step;
    rig.step = clamp(i, 0, rig.spec.steps.length - 1);
    rig.t = clamp(t || 0, 0, 1);
    rig.hold = 0;
    draw();
    if (instant || was !== rig.step) aim(rig.step, instant);
    tell();
  }

  function play(on) {
    if (!rig) return;
    // Al final del todo, «reproducir» empieza otra vez.
    if (on && rig.step === rig.spec.steps.length - 1 && rig.t >= 1) go(0, 0);
    rig.playing = !!on;
    rig.last = 0;
    tell();
  }

  function step(now) {
    if (!rig) return;
    const dt = rig.last ? Math.min((now - rig.last) / 1000, 0.1) : 0;
    rig.last = now;
    if (rig.move && rig.follow) {
      const m = rig.move;
      m.at = Math.min(1, m.at + dt / 1.1);
      const e = ease(m.at);
      K.camera().position.lerpVectors(m.from, m.to.pos, e);
      K.controls.target.lerpVectors(m.fromT, m.to.target, e);
      if (m.at >= 1) rig.move = null;
    }
    if (!rig.playing) return;
    if (rig.t < 1) {
      rig.t = Math.min(1, rig.t + dt / Math.max(0.5, rig.spec.steps[rig.step].seconds || 4));
      draw();
      if (rig.t >= 1 || !rig.told || now - rig.told > 120) { rig.told = now; tell(); }
      return;
    }
    // Un momento quieto para leer el paso antes de seguir.
    rig.hold += dt;
    if (rig.hold < 1.2) return;
    if (rig.step < rig.spec.steps.length - 1) go(rig.step + 1, 0);
    else { rig.playing = false; tell(); }
  }

  // Cómo queda un paso, en una imagen (para el PDF y el Word).
  function still(i, w, h) {
    if (!rig) return null;
    const cam = K.camera(), old = { step: rig.step, t: rig.t, playing: rig.playing };
    const pos = cam.position.clone(), target = K.controls.target.clone();
    rig.step = clamp(i, 0, rig.spec.steps.length - 1);
    rig.t = 1;
    draw();
    const to = shot(rig.step, w / h);
    cam.position.copy(to.pos);
    cam.lookAt(to.target);
    const url = K.snapshot(w, h);
    rig.step = old.step;
    rig.t = old.t;
    draw();
    cam.position.copy(pos);
    K.controls.target.copy(target);
    K.controls.update();
    return url.slice(url.indexOf(',') + 1);
  }

  // Si se gira a mano, la cámara se queda donde la ha dejado cada uno hasta
  // el paso siguiente.
  K.controls.addEventListener('start', () => { if (rig) { rig.follow = false; rig.move = null; } });
  K.onFrame((now) => { step(now); return !!rig && (rig.playing || !!rig.move); });
  window.irisRig = { load, go, play, still, clear };
  K.post({ type: 'rigReady' });
})();
