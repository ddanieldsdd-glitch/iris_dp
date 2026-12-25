// Visor 3D de IRIS: dibuja la escena resuelta (formato iris.scene3d v1)
// que le manda la app. No guarda nada: Dart manda la escena y aquí solo se
// dibuja y se avisa de lo que se toca.
//
// Dart → JS: iris.load(escena), iris.view('top'|'front'|'right'|'iso'),
//            iris.set({cones, roof, ortho, bg, names}), iris.select(id).
// JS → Dart: flutter_inappwebview.callHandler('iris', {type, …}).
'use strict';

(function () {
  const msg = document.getElementById('msg');
  if (typeof THREE === 'undefined' || !THREE.OrbitControls) {
    msg.textContent = 'No se ha podido cargar three.js.';
    return;
  }

  // Calibración heredada de la luz de IRIS (three r147): los hex se leen tal
  // cual, como valores lineales (los `albedoRgb` y el `baseColor` del glTF
  // que llega a Unreal cuentan con ello), sin la conversión sRGB moderna.
  THREE.ColorManagement.enabled = false;
  // «Luz de siempre» (sin exposición de cámara): la intensidad antigua iba
  // multiplicada por π y la caída era lineal hasta `distance`. three moderno
  // ya no lo trae, así que un `decay` negativo pide aquí esa caída.
  const LEGACY_DECAY = -1;
  const FALLOFF_HEAD = 'float getDistanceAttenuation( const in float lightDistance, const in float cutoffDistance, const in float decayExponent ) {';
  THREE.ShaderChunk.lights_pars_begin = THREE.ShaderChunk.lights_pars_begin.replace(FALLOFF_HEAD, FALLOFF_HEAD +
    '\n\tif ( decayExponent < 0.0 ) return cutoffDistance > 0.0 ? pow( saturate( 1.0 - lightDistance / cutoffDistance ), - decayExponent ) : 1.0;\n');
  // r147 no descontaba de la luz ambiente lo que se lleva el especular.
  const AMBIENT_LOSS = 'BRDF_Lambert( material.diffuseContribution ) * ( 1.0 - singleScattering - multiScattering );';
  THREE.ShaderChunk.lights_physical_pars_fragment = THREE.ShaderChunk.lights_physical_pars_fragment.replace(AMBIENT_LOSS, 'BRDF_Lambert( material.diffuseContribution );');
  // Las luces que no llegan a un punto no se calculan ahí (G.9b): las que le
  // dan por detrás, las que lo dejan fuera de su cono y las que aportan menos
  // de una diezmilésima de lo que expone bien. Con la exposición de IRIS esa
  // luz vale siempre 340/120, sea cual sea el ISO, el obturador o el
  // diafragma. La imagen es la misma y los sets con muchas luces van varias
  // veces más rápido. Si una versión nueva de three.js cambia estos textos,
  // el visor sigue como antes, solo que más lento (hay una prueba que avisa).
  const LIGHT_CUT = ((340 / 120) * 1e-4).toFixed(7);
  function skipFarLights(chunk) {
    const infos = ['getPointLightInfo( pointLight, geometryPosition, directLight );', 'getSpotLightInfo( spotLight, geometryPosition, directLight );'];
    const direct = 'RE_Direct( directLight, geometryPosition, geometryNormal, geometryViewDir, geometryClearcoatNormal, material, reflectedLight );';
    const area = 'RE_Direct_RectArea( rectAreaLight, geometryPosition, geometryNormal, geometryViewDir, geometryClearcoatNormal, material, reflectedLight );';
    if (![...infos, direct, area].every((s) => chunk.includes(s))) return chunk;
    let out = chunk;
    for (const info of infos) {
      const at = out.indexOf(info) + info.length;
      const call = out.indexOf(direct, at);
      if (call < 0) return chunk;
      // `visible` también ahorra leer el mapa de sombra.
      out = out.slice(0, at) +
        `\n\t\tdirectLight.visible = max( max( directLight.color.r, directLight.color.g ), directLight.color.b ) > ${LIGHT_CUT} && dot( geometryNormal, directLight.direction ) > 0.0;` +
        out.slice(at, call) + 'if ( directLight.visible ) ' + out.slice(call);
    }
    // Una superficie alumbra como mucho su luminancia por su área / d².
    return out.replace(area, `{
\t\t\tvec3 toArea = rectAreaLight.position - geometryPosition;
\t\t\tfloat areaPower = max( max( rectAreaLight.color.r, rectAreaLight.color.g ), rectAreaLight.color.b ) * 4.0 * length( rectAreaLight.halfWidth ) * length( rectAreaLight.halfHeight );
\t\t\tif ( areaPower > ${LIGHT_CUT} * dot( toArea, toArea ) ) ${area}
\t\t}`);
  }
  // Un tubo alumbra a lo largo, no desde su centro (G.2). Va como luz puntual
  // con la media longitud en `distance` (más TUBE_REACH, porque three.js usa
  // ese campo como alcance del mapa de sombra) y el eje en `decay` (por debajo de
  // −1,5, que no usa nadie más), y aquí se suma la luz de toda la línea, que
  // tiene fórmula exacta. De lejos da lo mismo que el punto de antes.
  const TUBE_REACH = 40;
  let tubesReady = false;
  function lineLights(chunk) {
    const info = 'getPointLightInfo( pointLight, geometryPosition, directLight );';
    if (!chunk.includes(info)) return chunk;
    tubesReady = true;
    return chunk.replace(info, info + `
\t\tif ( pointLight.decay < - 1.5 ) {
\t\t\tfloat code = - pointLight.decay - 2.0;
\t\t\tfloat codeX = floor( code / 2048.0 );
\t\t\tvec2 oct = vec2( codeX, code - codeX * 2048.0 ) / 2047.0 * 2.0 - 1.0;
\t\t\tvec3 axis = vec3( oct, 1.0 - abs( oct.x ) - abs( oct.y ) );
\t\t\tfloat fold = max( - axis.z, 0.0 );
\t\t\taxis.xy += mix( vec2( fold ), vec2( - fold ), step( 0.0, axis.xy ) );
\t\t\taxis = normalize( ( viewMatrix * vec4( axis, 0.0 ) ).xyz );
\t\t\tfloat halfLen = pointLight.distance - ${TUBE_REACH}.0;
\t\t\tvec3 toMid = pointLight.position - geometryPosition;
\t\t\tfloat along = dot( toMid, axis );
\t\t\tvec3 across = toMid - axis * along;
\t\t\tfloat rA = length( toMid - axis * halfLen ), rB = length( toMid + axis * halfLen );
\t\t\tfloat side = max( length( across ), 0.01 ), inA = 1.0 / ( rA * rA ), inB = 1.0 / ( rB * rB );
\t\t\tfloat facing = ( along + halfLen ) * inB - ( along - halfLen ) * inA + atan( side * 2.0 * halfLen, side * side + along * along - halfLen * halfLen ) / side;
\t\t\tvec3 flux = ( across / side * max( facing, 0.0 ) + axis * side * ( inA - inB ) ) / ( 4.0 * halfLen );
\t\t\tfloat amount = length( flux );
\t\t\tdirectLight.direction = flux / max( amount, 1e-6 );
\t\t\tdirectLight.color = pointLight.color * amount;
\t\t}`);
  }
  function makeTube(light, axis, lengthM) {
    // El eje, en octaedro de 11 + 11 bits: cabe exacto en un float.
    const s = Math.abs(axis.x) + Math.abs(axis.y) + Math.abs(axis.z);
    let x = axis.x / s, y = axis.y / s;
    if (axis.z < 0) [x, y] = [(1 - Math.abs(y)) * (x >= 0 ? 1 : -1), (1 - Math.abs(x)) * (y >= 0 ? 1 : -1)];
    const bits = (v) => Math.round((v * 0.5 + 0.5) * 2047);
    light.distance = TUBE_REACH + lengthM / 2;
    light.decay = -(2 + bits(x) * 2048 + bits(y));
    light.userData.tube = true;
  }
  // El margen de las sombras, en metros de verdad (2 cm más un 1 % de la
  // distancia): el de three.js va en profundidad del mapa, que de cerca mancha
  // y de lejos deja pasar luz por el pie de las paredes, y el de la normal
  // falla en paredes vistas por su revés. `bias` lleva aquí −n·f/(f−n).
  let metricBias = false;
  const biasFor = (c, fallback) => (metricBias ? -(c.near * c.far) / (c.far - c.near) : fallback);
  function metricShadows(chunk) {
    const spot = 'spotLightShadow.shadowBias, spotLightShadow.shadowRadius, vSpotLightCoord[ i ]';
    const point = 'pointLightShadow.shadowBias, pointLightShadow.shadowRadius, vPointShadowCoord[ i ]';
    if (!chunk.includes(spot) || !chunk.includes(point)) return chunk;
    metricBias = true;
    const by = (w) => `( 1.0 / max( ${w} * 0.99 - 0.02, 1e-3 ) - 1.0 / max( ${w}, 1e-3 ) )`;
    const deep = 'max( max( abs( vPointShadowCoord[ i ].x ), abs( vPointShadowCoord[ i ].y ) ), abs( vPointShadowCoord[ i ].z ) )';
    return chunk
      .replace(spot, spot.replace('shadowBias', 'shadowBias * ' + by('vSpotLightCoord[ i ].w')))
      .replace(point, point.replace('shadowBias', 'shadowBias * ' + by(deep)));
  }
  THREE.ShaderChunk.lights_fragment_begin = metricShadows(lineLights(skipFarLights(THREE.ShaderChunk.lights_fragment_begin)));
  // Una textura repetida se nota: el mismo mapa, visto mucho más grande, le da
  // manchas anchas sin cambiar lo que refleja de media (IRIS_WEAR).
  if (THREE.ShaderChunk.map_fragment.includes('diffuseColor *= sampledDiffuseColor;')) {
    THREE.ShaderChunk.map_fragment = THREE.ShaderChunk.map_fragment.replace('diffuseColor *= sampledDiffuseColor;', `diffuseColor *= sampledDiffuseColor;
\t#ifdef IRIS_WEAR
\t\tvec3 wearMean = textureLod( map, vMapUv, 12.0 ).rgb;
\t\tvec3 wear = texture2D( map, vMapUv * 0.137 + 0.31 ).rgb + texture2D( map, vMapUv.yx * 0.071 + 0.17 ).rgb;
\t\tdiffuseColor.rgb *= clamp( mix( vec3( 1.0 ), wear * 0.5 / max( wearMean, vec3( 0.01 ) ), 0.9 ), 0.4, 1.6 );
\t#endif`);
  }
  // Va aparte porque three.js no copia los `defines` al clonar.
  const worn = (m) => { if (m.map && m.defines) m.defines.IRIS_WEAR = ''; return m; };
  // La sombra de contacto (R.1) solo quita luz de rebote y de cielo: la de los
  // focos ya tiene su sombra, y es la que se mide. Un paño claro devuelve
  // parte de lo que se pierde en el rincón.
  const AO_TAIL = '#ifdef USE_AOMAP\n\tfloat ambientOcclusion';
  const aoReady = (THREE.ShaderChunk.aomap_fragment || '').startsWith(AO_TAIL);
  const aoUniforms = { irisAo: { value: null }, irisAoBox: { value: new THREE.Vector4() } };
  if (aoReady) {
    THREE.ShaderChunk.lights_pars_begin = 'uniform sampler2D irisAo;\nuniform vec4 irisAoBox;\n' + THREE.ShaderChunk.lights_pars_begin;
    THREE.ShaderChunk.aomap_fragment += `
#if defined( RE_IndirectDiffuse ) && defined( OPAQUE )
	if ( irisAoBox.z > 0.0 ) {
		ivec2 aoSize = textureSize( irisAo, 0 );
		vec2 aoAt = ( gl_FragCoord.xy - irisAoBox.xy ) / irisAoBox.zw * vec2( aoSize ) - 0.5;
		vec2 aoF = fract( aoAt );
		float aoSum = 0.0, aoW = 0.0;
		for ( int i = 0; i < 4; i ++ ) {
			ivec2 o = ivec2( i & 1, i >> 1 );
			vec2 s = texelFetch( irisAo, clamp( ivec2( floor( aoAt ) ) + o, ivec2( 0 ), aoSize - 1 ), 0 ).rg;
			float w = ( o.x == 1 ? aoF.x : 1.0 - aoF.x ) * ( o.y == 1 ? aoF.y : 1.0 - aoF.y );
			w = ( w + 1e-3 ) * max( 1e-4, 1.0 - abs( s.g - vViewPosition.z ) / ( 0.04 * vViewPosition.z + 0.02 ) );
			aoSum += s.r * w; aoW += w;
		}
		float ao = aoSum / aoW;
		vec3 aoTint = clamp( diffuseColor.rgb, 0.0, 1.0 );
		#ifdef RE_IndirectSpecular
			reflectedLight.indirectSpecular *= ao;
		#endif
		reflectedLight.indirectDiffuse *= max( vec3( ao ), ( ( ao * ( 2.0404 * aoTint - 0.3324 ) + ( 0.6417 - 4.7951 * aoTint ) ) * ao + ( 2.7552 * aoTint + 0.6903 ) ) * ao );
	}
#endif`;
    THREE.ShaderChunk.aomap_fragment += `
#if defined( RE_IndirectSpecular ) && defined( USE_ENVMAP ) && ! defined( OPAQUE ) && ! defined( USE_TRANSMISSION )
	// El reflejo de un cristal no se vuelve transparente con él.
	reflectedLight.indirectSpecular /= max( diffuseColor.a, 0.08 );
#endif`;
  }
  // El aire lejano: más claro hacia el sol que en contra, como el cielo que
  // tiene detrás. Son factores sobre el color de la bruma; con humo o niebla,
  // que van parejos, valen 1.
  const giUniforms = {};
  const airUniforms = {
    irisAirSun: { value: new THREE.Vector3(1, 1, 1) }, irisAirAway: { value: new THREE.Vector3(1, 1, 1) }, irisAirAt: { value: new THREE.Vector2(1, 0) },
  };
  const AIR = `uniform vec3 irisAirSun, irisAirAway; uniform vec2 irisAirAt;
    vec3 irisAir(vec2 d) { return mix(irisAirAway, irisAirSun, pow(max(0.5 + 0.5 * dot(d / max(length(d), 1e-4), irisAirAt), 0.0), 3.0)); }`;
  const FOG_DEPTH = 'vFogDepth = - mvPosition.z;', FOG_MIX = 'mix( gl_FragColor.rgb, fogColor, fogFactor )';
  const airReady = (THREE.ShaderChunk.fog_vertex || '').includes(FOG_DEPTH) && (THREE.ShaderChunk.fog_fragment || '').includes(FOG_MIX);
  if (airReady) {
    THREE.ShaderChunk.fog_pars_vertex += '\n#ifdef USE_FOG\n\tvarying vec2 vIrisAir;\n#endif';
    THREE.ShaderChunk.fog_vertex = THREE.ShaderChunk.fog_vertex.replace(FOG_DEPTH, FOG_DEPTH + '\n\tvIrisAir = ( transpose( mat3( viewMatrix ) ) * mvPosition.xyz ).xz;');
    THREE.ShaderChunk.fog_pars_fragment += '\n#ifdef USE_FOG\n\tvarying vec2 vIrisAir;\n\t' + AIR + '\n#endif';
    THREE.ShaderChunk.fog_fragment = THREE.ShaderChunk.fog_fragment.replace(FOG_MIX, 'mix( gl_FragColor.rgb, fogColor * irisAir( vIrisAir ), fogFactor )');
  }
  // Con el sitio nuevo y seco no se paga nada: ni cuentas ni la textura del reflejo,
  // que con todas las sombras no cabría.
  let wetNow = false, ageNow = false;
  const ground = () => (wetNow ? 'w' : '') + (ageNow ? 'a' : '');
  THREE.MeshStandardMaterial.prototype.customProgramCacheKey = function () { return this.onBeforeCompile.toString() + ground(); };
  THREE.Material.prototype.onBeforeCompile = function (shader) {
    Object.assign(shader.uniforms, aoUniforms, airUniforms, giUniforms, wetUniforms);
    if (this.isMeshStandardMaterial) shader.fragmentShader = (wetNow ? '#define IRIS_WETTED\n' : '') + (ageNow ? '#define IRIS_AGED\n' : '') + shader.fragmentShader;
  };
  // Los reflejos (R.2) salen de una vista de 360° tomada en el set. La luz
  // difusa ya la dan las sondas, así que de ahí solo se coge el brillo; donde
  // hay más o menos luz que en el punto de la toma, se ajusta con ellas. Lo
  // mate no lleva: su medida de reflectancia ya lo cuenta.
  const IBL_DIFFUSE = 'iblIrradiance += getIBLIrradiance( geometryNormal );', IBL_GLOSS = 'radiance += iblRadiance;';
  const mirrorReady = [IBL_DIFFUSE, IBL_GLOSS].every((s) => (THREE.ShaderChunk.lights_fragment_maps || '').includes(s));
  if (mirrorReady) {
    THREE.ShaderChunk.lights_fragment_maps = THREE.ShaderChunk.lights_fragment_maps.replace(IBL_DIFFUSE, '').replace(IBL_GLOSS, `#ifdef STANDARD
		const vec3 irisLum = vec3( 0.2126, 0.7152, 0.0722 );
		float irisHere = dot( irradiance, irisLum ), irisThere = dot( getIBLIrradiance( geometryNormal ), irisLum );
		iblRadiance *= mix( 1.0, clamp( irisHere / max( irisThere, 1e-9 ), 0.0, 4.0 ), smoothstep( 0.1, 0.6, material.roughness ) )
			* mix( 1.0 - smoothstep( 0.7, 0.95, material.roughness ), 1.0, material.metalness );
		#ifdef IRIS_WETTED
			if ( irisWetness > 0.0 && irisWet.w > 0.0 ) iblRadiance = mix( iblRadiance, irisFlatMirror( irisWetAt, irisWetTilt, material.roughness, dot( geometryNormal, geometryViewDir ) ), irisWetness );
		#endif
	#endif
	radiance += iblRadiance;`);
  }
  // El suelo mojado (N.1): el agua lo oscurece y lo alisa, y en los charcos
  // es un espejo. Lo que refleja es la escena vista desde debajo del suelo
  // (`wetMirror`), así que salen personas, letreros y focos en su sitio. En
  // una sala cerrada no llueve.
  const wetUniforms = {
    irisWet: { value: new THREE.Vector4() }, // cuánto, charcos, cota, si hay espejo
    irisAge: { value: 0 }, irisFlat: { value: null }, irisFlatAt: { value: new THREE.Matrix4() }, irisFlatPx: { value: new THREE.Vector2(1, 1) },
  };
  const wetReady = mirrorReady && (THREE.ShaderChunk.lights_pars_begin || '').length > 0;
  if (wetReady) {
    THREE.ShaderChunk.lights_pars_begin += `
#if defined( IRIS_WETTED ) || defined( IRIS_AGED )
float irisHash( vec2 p ) { vec3 q = fract( vec3( p.xyx ) * 0.1031 ); q += dot( q, q.yzx + 33.33 ); return fract( ( q.x + q.y ) * q.z ); }
float irisNoise( vec2 p ) {
	vec2 i = floor( p ), f = p - i; f = f * f * ( 3.0 - 2.0 * f );
	return mix( mix( irisHash( i ), irisHash( i + vec2( 1.0, 0.0 ) ), f.x ), mix( irisHash( i + vec2( 0.0, 1.0 ) ), irisHash( i + 1.0 ), f.x ), f.y );
}
#endif
#ifdef IRIS_AGED
uniform float irisAge;
#endif
#ifdef IRIS_WETTED
uniform vec4 irisWet;
uniform sampler2D irisFlat;
uniform mat4 irisFlatAt;
uniform vec2 irisFlatPx; // píxeles por radián; alto
// Una superficie rugosa vista de refilón estira el reflejo hacia la cámara:
// a lo ancho se borra poco y a lo alto, mucho.
vec3 irisFlatMirror( vec3 at, vec2 tilt, float roughness, float facing ) {
	vec4 q = irisFlatAt * vec4( at, 1.0 );
	vec2 uv = q.xy / q.w + tilt * 0.04;
	float spread = 2.0 * roughness * roughness * irisFlatPx.x;
	float tall = min( spread, irisFlatPx.y * 0.35 );
	float lod = log2( max( max( spread * max( facing, 0.02 ), tall / 5.0 ), 1.0 ) );
	vec3 sum = vec3( 0.0 );
	float total = 0.0;
	for ( int i = - 4; i <= 4; i ++ ) {
		float t = float( i ) / 4.0, w = exp( - 2.0 * t * t );
		sum += min( textureLod( irisFlat, uv + vec2( 0.0, t * tall / irisFlatPx.y ), lod ).rgb, vec3( 200.0 ) ) * w;
		total += w;
	}
	return sum / total;
}
#endif`;
    // El desgaste (G.4): suciedad que salpica al pie de la pared, chorretones,
    // manchas de humedad y suelo pisado. Va por la posición en el set, así
    // que no se repite ni se corta entre dos paredes. Lo fino se retira de
    // lejos, antes de que parpadee.
    THREE.ShaderChunk.emissivemap_fragment += `
#if defined( IRIS_AGED ) && defined( IRIS_WEAR )
{
	vec3 n = normalize( ( vec4( nonPerturbedNormal, 0.0 ) * viewMatrix ).xyz );
	vec3 p = cameraPosition - ( vec4( vViewPosition, 0.0 ) * viewMatrix ).xyz;
	float each = max( length( dFdx( p ) ), length( dFdy( p ) ) ), fine = 1.0 - smoothstep( 0.03, 0.15, each );
	float foot = 0.0, indoors = 0.0;
	#if NUM_LIGHT_PROBE_GRIDS > 0
		int room = irisRoomAt( p, n );
		if ( room >= 0 ) { foot = irisRoomEdges[ room ].z; indoors = irisRoomRes[ room ].w; }
	#endif
	float dirt = 0.0, damp = 0.0;
	if ( abs( n.y ) < 0.5 ) {
		float along = dot( p.xz, normalize( vec2( - n.z, n.x ) ) ), h = p.y - foot;
		vec2 q = vec2( along + floor( n.x * 3.0 + 0.5 ) * 7.0 + floor( n.z * 3.0 + 0.5 ) * 13.0, h );
		float ragged = irisNoise( q * vec2( 1.1, 0.0 ) ) * 0.6 + irisNoise( q * vec2( 5.0, 3.0 ) ) * 0.4;
		float reach = mix( 0.75, 0.25, indoors ) * ( 0.35 + ragged );
		dirt = ( 1.0 - smoothstep( 0.0, reach, h ) ) * ( 0.65 + 0.35 * mix( 0.5, irisNoise( q * 23.0 ), fine ) );
		// El agua baja: manchas largas y estrechas, por tramos.
		float run = irisNoise( vec2( q.x * 7.0, h * 0.35 ) ) * 0.65 + irisNoise( vec2( q.x * 19.0, h * 0.8 + 9.0 ) ) * 0.35;
		float where = smoothstep( 0.45, 0.8, irisNoise( vec2( q.x * 0.45 + 31.0, 2.0 ) ) );
		dirt = max( dirt, smoothstep( 0.45, 0.85, mix( 0.5, run, fine ) ) * where * mix( 0.6, 0.2, indoors ) );
		damp = smoothstep( 0.35, 0.95, irisNoise( q * vec2( 0.45, 0.35 ) + 57.0 ) * 0.6 + irisNoise( q * vec2( 2.3, 1.1 ) + 11.0 ) * 0.25 + irisNoise( q * 9.0 + 5.0 ) * 0.15 );
	} else {
		vec2 q = p.xz;
		float broad = irisNoise( q * 0.4 + 3.0 ) * 0.6 + irisNoise( q * 1.7 + 71.0 ) * 0.4;
		dirt = smoothstep( 0.45, 0.8, broad ) * 0.6;
		if ( n.y > 0.5 ) dirt = max( dirt, smoothstep( 0.84, 0.92, irisNoise( q * 13.0 + 23.0 ) ) * 0.4 * fine );
		damp = smoothstep( 0.4, 0.9, irisNoise( q * 0.23 + 91.0 ) * 0.7 + irisNoise( q * 1.3 + 7.0 ) * 0.3 );
	}
	diffuseColor.rgb *= mix( vec3( 1.0 ), vec3( 0.42, 0.38, 0.33 ), dirt * irisAge ) * mix( vec3( 1.0 ), vec3( 0.74, 0.72, 0.68 ), damp * irisAge );
	roughnessFactor = mix( roughnessFactor, max( roughnessFactor, 0.92 ), dirt * irisAge );
}
#endif
#ifdef IRIS_WETTED
float irisWetness = 0.0;
vec3 irisWetAt = vec3( 0.0 );
vec2 irisWetTilt = vec2( 0.0 );
if ( irisWet.x > 0.0 ) {
	vec3 up = normalize( ( vec4( nonPerturbedNormal, 0.0 ) * viewMatrix ).xyz );
	irisWetAt = cameraPosition - ( vec4( vViewPosition, 0.0 ) * viewMatrix ).xyz;
	float each = length( fwidth( irisWetAt.xz ) );
	bool here = up.y > 0.9 && abs( irisWetAt.y - irisWet.z ) < 0.35;
	#if NUM_LIGHT_PROBE_GRIDS > 0
		if ( here ) { int room = irisRoomAt( irisWetAt + vec3( 0.0, 0.3, 0.0 ), up ); if ( room >= 0 && irisRoomRes[ room ].w > 0.5 ) here = false; }
	#endif
	if ( here ) {
		// Los charcos se juntan donde el suelo se hunde; de lejos, su media.
		vec2 p = irisWetAt.xz;
		float low = irisNoise( p * 0.33 ) * 0.55 + irisNoise( p * 0.9 + 17.0 ) * 0.3 + irisNoise( p * 3.1 + 5.0 ) * 0.15;
		float edge = irisWet.y > 0.5 ? 0.5 : 0.66;
		float pool = mix( smoothstep( edge, edge + 0.05, low ), irisWet.y > 0.5 ? 0.45 : 0.1, smoothstep( 0.4, 2.0, each ) );
		irisWetness = irisWet.x;
		diffuseColor.rgb *= mix( 1.0, 0.5, irisWetness );
		roughnessFactor = mix( roughnessFactor, mix( 0.3 + 0.12 * irisNoise( p * 1.7 + 40.0 ), 0.05, pool ), irisWetness );
		normal = normalize( mix( normal, nonPerturbedNormal, max( 0.6, pool ) * irisWetness ) );
		irisWetTilt = ( ( vec4( normal - nonPerturbedNormal, 0.0 ) * viewMatrix ).xyz ).xz;
	}
}
#endif`;
  }
  let physicalLights = false;
  const power = (v) => (physicalLights ? v : v * Math.PI);

  // Ejes de la escena: x, y en planta y z arriba. three.js usa y arriba:
  // (x, y, z) → (x, z, −y) conserva la mano derecha.
  const V = (x, y, z) => new THREE.Vector3(x, z, -y);
  const clamp = (v, a, b) => Math.max(a, Math.min(b, v));
  const lerp = (a, b, t) => a + (b - a) * t;

  function post(message) {
    const bridge = window.flutter_inappwebview;
    if (bridge && bridge.callHandler) bridge.callHandler('iris', message);
  }

  // ── Escena, cámaras y controles ──────────────────────────────────────────
  let renderer;
  try {
    renderer = new THREE.WebGLRenderer({ antialias: true });
  } catch (e) {
    msg.textContent = 'Este equipo no tiene WebGL 2, que necesita el visor 3D.';
    return;
  }
  renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
  renderer.outputColorSpace = THREE.SRGBColorSpace;
  renderer.autoClear = false;
  // Luces reales a la vez: lo que permiten los uniforms de este equipo (cada
  // foco gasta unos 7), con un tope más bajo en iPad y iPhone. Si aun así no
  // llega a 25 fps ni bajando la resolución, se rebaja (watchFrames).
  const MIN_LIGHTS = 14;
  const lightCap = Math.max(MIN_LIGHTS, Math.min(Math.floor((renderer.capabilities.maxFragmentUniforms - 160) / 7), navigator.maxTouchPoints > 1 ? 24 : 40));
  let lightBudget = lightCap;
  // Telas y rebotes como luces de área (no dan sombra, igual que antes).
  const MAX_AREA = 8;
  let areaReady = false;
  renderer.shadowMap.enabled = true;
  renderer.shadowMap.type = THREE.PCFShadowMap;
  // Que pueda tener el foco: W A S D llegan al visor (F6.22.6).
  renderer.domElement.tabIndex = 0;
  renderer.domElement.style.outline = 'none';
  document.body.prepend(renderer.domElement);

  const scene = new THREE.Scene();
  let baseBg = '#1a2229';
  scene.background = new THREE.Color(baseBg);
  const camP = new THREE.PerspectiveCamera(45, 1, 0.05, 2000);
  const camO = new THREE.OrthographicCamera(-10, 10, 10, -10, -1000, 2000);
  let cam = camP;
  const controls = new THREE.OrbitControls(cam, renderer.domElement);
  controls.enableDamping = true;
  controls.dampingFactor = 0.12;
  controls.screenSpacePanning = true;
  controls.maxPolarAngle = Math.PI * 0.495;

  let root = new THREE.Group();
  scene.add(root);
  let cones = [];
  let roofs = [];
  let picks = [];
  let center = new THREE.Vector3();
  let radius = 20;
  let anim = null;
  // La cuadrícula del suelo de la escena cargada.
  let floorGrid = null;
  // Si la escena cargada lleva el cielo calculado.
  let domeOn = false;
  let showCones = true;
  let showRoof = true;
  // Capas que se pueden ocultar desde la app.
  const LAYERS = ['walls', 'glass', 'drapes', 'pillars', 'rig', 'fixtures', 'people', 'props'];
  const shown = { walls: true, glass: true, drapes: true, pillars: true, rig: true, fixtures: true, people: true, props: true };
  // Colores por categoría (los manda la app, los mismos que en la planta) y
  // etiquetas con el nombre de cada pieza.
  let palette = {};
  let showNames = false;
  // Vista «Claro» (F6.22.5): luz de trabajo pareja, sin sombras ni luz de
  // los focos, y con todos los nombres.
  let clearView = false;
  // Miniaturas 3/4 de los assets de Unreal (F6.20 B4): clave → textura.
  const thumbTex = {};
  const labelsGroup = new THREE.Group();
  let labels = [];
  scene.add(labelsGroup);
  let L = {};
  let lastScene = null;
  // Escaneos: se cargan una vez por archivo y se recolocan en cada escena.
  const scansGroup = new THREE.Group();
  scene.add(scansGroup);
  const scanCache = {};
  const scanWrappers = {};
  let floorLight = null;
  let measuring = false;
  let measurePts = [];
  let measureGroup = null;

  // Marco de la cámara: lo que entra en el plano.
  const frame = document.createElement('div');
  frame.style.cssText = 'position:absolute;border:2px solid rgba(232,150,63,.9);pointer-events:none;display:none';
  // Los datos del visor, como en el de una ARRI: arriba FPS, obturador,
  // diafragma, EI y ND; abajo la óptica, la cámara, el foco y el formato.
  // Fuera del marco si cabe; si no, dentro, sobre una franja oscura.
  const hudRow = () => {
    const d = document.createElement('div');
    d.style.cssText = 'position:absolute;left:0;right:0;display:flex;justify-content:space-between;align-items:baseline;gap:10px;padding:0 6px;color:#fff;white-space:nowrap;overflow:hidden;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-weight:600';
    return d;
  };
  const hudTop = hudRow(), hudBottom = hudRow();
  // El marco antiguo: solo para quien lo lea (pruebas), no se ve.
  const frameLabel = document.createElement('div');
  frameLabel.style.display = 'none';
  function hudFill(row, items, px) {
    row.textContent = '';
    for (const [k, v, color] of items) {
      const cell = document.createElement('span');
      if (k) {
        const key = document.createElement('span');
        key.textContent = k + ' ';
        key.style.cssText = 'color:#8d939a;font-weight:500;font-size:' + Math.round(px * 0.8) + 'px';
        cell.appendChild(key);
      }
      const val = document.createElement('span');
      val.textContent = v;
      if (color) val.style.color = color;
      cell.appendChild(val);
      row.appendChild(cell);
    }
  }
  function placeHud(boxW, margin, brandH) {
    if (!camView) return;
    const q = camView.data || {};
    const px = Math.max(9, Math.min(13, boxW / 52));
    const rowH = px + 10;
    const outside = margin >= rowH;
    const fix = (n, d) => Number(n || 0).toFixed(d);
    const t = q.tStop || 0;
    const nd = q.nd || 0;
    hudFill(hudTop, [
      ['FPS', fix(q.fps || 24, 3)],
      boxW > 300 ? ['SHUTTER', fix(q.shutterDeg || 180, 1)] : null,
      ['IRIS', 'T ' + (t >= 10 ? Math.round(t) : fix(t, 1))],
      ['EI', String(Math.round(q.iso || 800))],
      ['ND', nd > 0 ? fix(nd * 0.3, 1) : '0'],
    ].filter(Boolean), px);
    hudFill(hudBottom, [
      ['FCL', camView.lensMm ? fix(camView.lensMm, 1) + 'mm' : '—'],
      ['', q.name || '', '#e8963f'],
      boxW > 300 ? ['FOCO', camView.focusM ? fix(camView.focusM, 1) + ' m' : '—'] : null,
      // Si no caben todas las luces de verdad, cuántas se ven así.
      litInfo.lit < litInfo.on ? ['LUZ', litInfo.lit + '/' + litInfo.on, '#f2b33d'] : null,
      // La lente no cubre el modo de sensor.
      coverage ? ['', coverage.porthole ? 'PORTHOLE' : 'VIÑETEO', '#f2b33d'] : null,
      q.sensorMode && boxW > 420 ? ['', q.sensorMode + (q.modePx && boxW > 560 ? ' ' + q.modePx : '')] : null,
      // Anamórfica: se ve desanamorfizada; el visor lo dice, como una ARRI.
      (q.squeeze || 1) > 1.01 ? ['DSQZ', fix(q.squeeze, 1) + '×'] : null,
      ['', aspectText(camView.aspect)],
    ].filter(Boolean), px);
    // El logo, sobre la franja de abajo si los datos van dentro; en marcos
    // pequeños, fuera.
    // La marca, centrada bajo la franja de datos de abajo (UI.15), en la
    // banda que placeFrame deja libre bajo el marco.
    vfMark.style.display = brandH > 0 ? 'flex' : 'none';
    if (brandH > 0) {
      const word = brandH * 0.62, label = Math.max(7, brandH * 0.2);
      vfMark.style.top = frame.clientHeight + 2 + (outside ? rowH + 2 : 0) + brandH * 0.08 + 'px';
      vfMark.style.bottom = '';
      vfMark.style.opacity = '.9';
      vfMarkLabel.style.cssText = 'font-size:' + label + 'px;letter-spacing:' + label * 0.45 + 'px;line-height:1;margin-bottom:' + brandH * 0.06 + 'px;opacity:.85';
      const [wordSvg, lensSvg] = vfMarkRow.children;
      wordSvg.setAttribute('width', String(word * 340 / 140));
      wordSvg.setAttribute('height', String(word));
      lensSvg.setAttribute('width', String(word * 0.5));
      lensSvg.setAttribute('height', String(word * 0.5));
      lensSvg.style.marginLeft = word * 0.06 + 'px';
      lensSvg.style.marginTop = -word * 0.08 + 'px';
    }
    for (const [row, top] of [[hudTop, true], [hudBottom, false]]) {
      row.style.fontSize = px + 'px';
      row.style.height = rowH + 'px';
      row.style.lineHeight = rowH + 'px';
      row.style.background = outside ? 'transparent' : 'rgba(0,0,0,.55)';
      row.style.top = top ? (outside ? -rowH - 2 : 0) + 'px' : '';
      row.style.bottom = top ? '' : (outside ? -rowH - 2 : 0) + 'px';
    }
  }
  // El calco (ST.2): una foto de la localización en transparencia dentro
  // del marco, para encajar la cámara con ella y modelar encima.
  const calco = document.createElement('img');
  calco.style.cssText = 'position:absolute;inset:0;width:100%;height:100%;object-fit:cover;opacity:.5;display:none;pointer-events:none';
  frame.appendChild(calco);
  // El círculo de imagen de la lente sobre el sensor (UI.14): si no lo
  // cubre, las esquinas (o todo el borde, en portholing) van a negro.
  const vignette = document.createElement('div');
  vignette.style.cssText = 'position:absolute;inset:0;pointer-events:none;display:none';
  frame.appendChild(vignette);
  let coverage = null;
  // El sensor entero alrededor de lo que se graba (UI.16), como las líneas
  // de encuadre de una ARRI: si el modo recorta (4K 16:9 en Open Gate), se
  // ve lo que el sensor ve y no se graba.
  const gate = document.createElement('div');
  gate.id = 'vf-gate';
  gate.style.cssText = 'position:absolute;pointer-events:none;display:none;border:1px dashed rgba(255,255,255,.55);box-sizing:border-box';
  const gateLabel = document.createElement('div');
  gateLabel.style.cssText = 'position:absolute;left:4px;bottom:3px;color:rgba(255,255,255,.7);font:600 9px ui-monospace,SFMono-Regular,Menlo,monospace;letter-spacing:.06em;white-space:nowrap';
  gateLabel.textContent = 'SENSOR';
  gate.appendChild(gateLabel);
  frame.appendChild(gate);
  // Las guías del visor (UI.15), como en una ARRI: tercios, cruceta central
  // grande o pequeña y punto, del color que se elija. Y lo de fuera del
  // marco, tan oscuro como se quiera.
  const guides = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  guides.id = 'vf-guides';
  guides.style.cssText = 'position:absolute;inset:0;width:100%;height:100%;pointer-events:none;overflow:visible';
  frame.appendChild(guides);
  let vfGuides = { shade: 0.45, thirds: false, crossLarge: false, crossSmall: false, dot: false, crossColor: '#FFFFFF', dotColor: '#FF3B30' };
  function setGuides(o) {
    vfGuides = Object.assign({}, vfGuides, o || {});
    placeFrame();
  }
  function drawGuides(boxW, boxH) {
    const g = vfGuides;
    const shade = Math.max(0, Math.min(1, Number(g.shade)));
    frame.style.boxShadow = shade > 0 ? '0 0 0 9999px rgba(0,0,0,' + shade + ')' : 'none';
    const cx = boxW / 2, cy = boxH / 2, m = Math.min(boxW, boxH);
    const out = [];
    // Cada raya, con un filo oscuro debajo para verse sobre cielo o pared.
    const line = (x1, y1, x2, y2, color, w) => {
      out.push('<line x1="' + x1 + '" y1="' + y1 + '" x2="' + x2 + '" y2="' + y2 + '" stroke="rgba(0,0,0,.45)" stroke-width="' + (w + 1.5) + '"/>');
      out.push('<line x1="' + x1 + '" y1="' + y1 + '" x2="' + x2 + '" y2="' + y2 + '" stroke="' + color + '" stroke-width="' + w + '"/>');
    };
    if (g.thirds) {
      for (const f of [1 / 3, 2 / 3]) {
        line(boxW * f, 0, boxW * f, boxH, 'rgba(255,255,255,.6)', 1);
        line(0, boxH * f, boxW, boxH * f, 'rgba(255,255,255,.6)', 1);
      }
    }
    const cross = (arm, w) => {
      line(cx - arm, cy, cx + arm, cy, g.crossColor, w);
      line(cx, cy - arm, cx, cy + arm, g.crossColor, w);
    };
    if (g.crossLarge) cross(m * 0.09, 1.5);
    if (g.crossSmall) cross(m * 0.03, 1.5);
    if (g.dot) {
      const r = Math.max(2, m * 0.006);
      out.push('<circle cx="' + cx + '" cy="' + cy + '" r="' + (r + 0.8) + '" fill="rgba(0,0,0,.45)"/>');
      out.push('<circle cx="' + cx + '" cy="' + cy + '" r="' + r + '" fill="' + g.dotColor + '"/>');
    }
    guides.setAttribute('viewBox', '0 0 ' + boxW + ' ' + boxH);
    guides.innerHTML = out.join('');
  }
  frame.appendChild(frameLabel);
  frame.appendChild(hudTop);
  frame.appendChild(hudBottom);
  // El logo de IRIS Viewfinder (UI.15), pequeño y tenue, centrado abajo:
  // IRIS, VIEWFINDER y el objetivo de la app (docs/branding/iris_logo.svg).
  const vfMark = document.createElement('div');
  vfMark.id = 'vf-mark';
  vfMark.style.cssText = 'position:absolute;left:50%;transform:translateX(-50%);display:flex;flex-direction:column;align-items:center;pointer-events:none;color:#fff;font-family:ui-sans-serif,-apple-system,Helvetica,sans-serif;font-weight:500;white-space:nowrap';
  const vfWord = '<path d="M0-100h26V0H0Z"/>'
    + '<path fill-rule="evenodd" d="M40 0V-100H104Q128-100 128-74V-66Q128-48 110-44L132 0H104L86-40H66V0ZM66-78H98Q104-78 104-72V-68Q104-62 98-62H66Z"/>'
    + '<path d="M146-100h26V0H146Z"/>'
    + '<path d="M276-100H212Q186-100 186-74V-62Q186-40 212-40H246Q250-40 250-36V-30Q250-26 246-26H186V0H250Q276 0 276-26V-38Q276-60 250-60H216Q212-60 212-64V-70Q212-74 216-74H276Z"/>';
  // Como la marca bajo el monitor de una ARRI (UI.15): VIEWFINDER encima,
  // en pequeño, e IRIS en su marco con el objetivo de la app arriba a la
  // derecha. El tamaño lo pone placeHud.
  const vfMarkLabel = document.createElement('span');
  vfMarkLabel.textContent = 'VIEWFINDER';
  const vfMarkRow = document.createElement('div');
  vfMarkRow.style.cssText = 'display:flex;align-items:flex-start';
  vfMarkRow.innerHTML = '<svg viewBox="-170 -70 340 140" aria-hidden="true">'
    + '<rect x="-165" y="-65" width="330" height="130" fill="none" stroke="#fff" stroke-width="10"/>'
    + '<g fill="#fff" transform="skewX(-12) scale(0.8) translate(-138,50)">' + vfWord + '</g></svg>'
    + '<svg viewBox="-36 -36 72 72" aria-hidden="true">'
    + '<circle r="34" fill="none" stroke="#E9E1D2" stroke-width="3.4"/><circle r="28.5" fill="none" stroke="#E9E1D2" stroke-opacity=".59" stroke-width="2"/><circle r="20.5" fill="none" stroke="#E9E1D2" stroke-opacity=".37" stroke-width="2"/><path d="M-23.02 -8.38A24.5 24.5 0 0 1 -3.41 -24.26" fill="none" stroke="#608CBE" stroke-width="7" stroke-linecap="round"/><circle r="7.2" fill="#181715"/><polygon points="1.13,-2.34 2.53,-0.58 2.03,1.62 0,2.6 -2.03,1.62 -2.53,-0.58 -1.13,-2.34" fill="#060605"/><g stroke="#E9E1D2" stroke-opacity=".88" stroke-width="1.8" stroke-linecap="round"><line x1="1.13" y1="-2.34" x2="6.08" y2="3.86"/><line x1="2.53" y1="-0.58" x2="0.77" y2="7.16"/><line x1="2.03" y1="1.62" x2="-5.12" y2="5.06"/><line x1="0" y1="2.6" x2="-7.15" y2="-0.84"/><line x1="-2.03" y1="1.62" x2="-3.8" y2="-6.12"/><line x1="-2.53" y1="-0.58" x2="2.41" y2="-6.78"/><line x1="-1.13" y1="-2.34" x2="6.81" y2="-2.34"/></g><circle r="7.2" fill="none" stroke="#E9E1D2" stroke-opacity=".82" stroke-width="2"/></svg>';
  vfMark.appendChild(vfMarkLabel);
  vfMark.appendChild(vfMarkRow);
  frame.appendChild(vfMark);
  document.body.appendChild(frame);
  function setCalco(o) {
    if (!o || !o.src) {
      calco.style.display = 'none';
      calco.removeAttribute('src');
      return;
    }
    if (calco.getAttribute('src') !== o.src) calco.src = o.src;
    calco.style.opacity = String(o.opacity === undefined ? 0.5 : o.opacity);
    calco.style.display = 'block';
  }
  let camView = null;
  let selectedBox = null;

  // Cubo de vistas, arriba a la derecha.
  const CUBE = 84, M = 10;
  const cubeScene = new THREE.Scene();
  const cubeCam = new THREE.PerspectiveCamera(35, 1, 0.1, 20);
  const faceNames = ['DER', 'IZQ', 'ARRIBA', 'ABAJO', 'FRENTE', 'FONDO'];
  const cubeMesh = new THREE.Mesh(
    new THREE.BoxGeometry(1, 1, 1),
    faceNames.map((t) => {
      const c = document.createElement('canvas');
      c.width = c.height = 128;
      const g = c.getContext('2d');
      g.fillStyle = '#e7ebee';
      g.fillRect(0, 0, 128, 128);
      g.strokeStyle = '#7b8792';
      g.lineWidth = 6;
      g.strokeRect(3, 3, 122, 122);
      g.fillStyle = '#1e2933';
      g.font = '600 ' + (t.length > 5 ? 22 : 26) + 'px -apple-system, Helvetica, Arial';
      g.textAlign = 'center';
      g.textBaseline = 'middle';
      g.fillText(t, 64, 66);
      const tx = new THREE.CanvasTexture(c);
      tx.colorSpace = THREE.SRGBColorSpace;
      return new THREE.MeshBasicMaterial({ map: tx, toneMapped: false });
    }),
  );
  cubeScene.add(cubeMesh);
  cubeScene.add(new THREE.LineSegments(
    new THREE.EdgesGeometry(cubeMesh.geometry),
    new THREE.LineBasicMaterial({ color: 0x55616b }),
  ));

  function size() { return { w: window.innerWidth, h: window.innerHeight }; }

  function resize() {
    const { w, h } = size();
    renderer.setSize(w, h, false);
    camP.aspect = w / Math.max(h, 1);
    camP.updateProjectionMatrix();
    orthoFrustum();
  }

  function orthoFrustum() {
    const { w, h } = size();
    const s = radius * 0.62;
    camO.left = -s * w / Math.max(h, 1);
    camO.right = s * w / Math.max(h, 1);
    camO.top = s;
    camO.bottom = -s;
    camO.updateProjectionMatrix();
  }

  window.addEventListener('resize', () => { resize(); placeFrame(); });

  // ── Toques ───────────────────────────────────────────────────────────────
  // El cubo cambia la vista. Un toque sin arrastrar selecciona. Arrastrar lo
  // seleccionado (foco, pilar, motor, persona, cámara) lo mueve por el
  // suelo; arrastrar el asa naranja de un foco cambia adónde apunta. Al
  // soltar se avisa a la app, que guarda y vuelve a mandar la escena.
  let down = null;
  let drag = null;
  let selectedId = null;
  let aimHandle = null;
  // Aro para girar y flecha para subir lo seleccionado (como en Unreal).
  let gizmo = null;
  const UP = new THREE.Vector3(0, 1, 0);

  // ── El gizmo como Unreal (UI.4) ────────────────────────────────────────
  // Q elegir, W mover por ejes, E girar, R escalar; sin modo, lo de antes
  // (arrastrar mueve, aro y flecha). El imán redondea lo que se arrastra:
  // metros al mover, grados al girar y veces al escalar (0 = sin imán).
  let gizmoMode = 'all';
  const snap = { move: 0, rotate: 0, scale: 0 };
  let scalableIds = new Set();
  const snapTo = (v, step) => (step > 0 ? Math.round(v / step) * step : v);
  function setGizmoMode(m) {
    gizmoMode = ['select', 'move', 'rotate', 'scale', 'all'].includes(m) ? m : 'all';
    if (selectedId) highlight(selectedId);
  }

  // Dibujar a mano (ST.2): paredes, un suelo o un volumen, tocando sus
  // esquinas en el suelo. Tocar la primera cierra; Intro, doble toque o
  // «Terminar» en la app acaban. La app pega los puntos y crea las piezas.
  let drawing = null;
  const drawMat = new THREE.LineBasicMaterial({ color: 0xe8963f, depthTest: false, transparent: true });
  const drawDot = new THREE.MeshBasicMaterial({ color: 0xe8963f, depthTest: false, transparent: true });
  function setDrawing(kind) {
    if (drawing) {
      scene.remove(drawing.group);
      dispose(drawing.group);
      drawing = null;
    }
    renderer.domElement.style.cursor = kind ? 'crosshair' : '';
    if (!kind) return;
    const group = new THREE.Group();
    const line = new THREE.Line(new THREE.BufferGeometry(), drawMat);
    line.renderOrder = 998;
    group.add(line);
    scene.add(group);
    drawing = { kind, closed: kind !== 'walls', pts: [], group, line, cursor: null };
  }
  function drawLayout() {
    if (!drawing) return;
    const pts = drawing.pts.map((p) => p.clone());
    if (drawing.cursor) pts.push(drawing.cursor.clone());
    if (drawing.closed && pts.length > 2) pts.push(pts[0].clone());
    drawing.line.geometry.dispose();
    drawing.line.geometry = new THREE.BufferGeometry().setFromPoints(pts.map((p) => p.clone().setY(p.y + 0.01)));
  }
  function drawClick(e) {
    const p = onPlane(e, 0);
    if (!p) return;
    const first = drawing.pts[0];
    if (first && drawing.pts.length > 2) {
      const a = first.clone().project(cam), { w, h } = size();
      const px = Math.hypot((a.x + 1) / 2 * w - e.clientX, (1 - a.y) / 2 * h - e.clientY);
      if (px < 14) {
        drawing.pts.push(first.clone());
        finishDraw();
        return;
      }
    }
    drawing.pts.push(p);
    const dot = new THREE.Mesh(new THREE.SphereGeometry(0.07, 12, 8), drawDot);
    dot.position.copy(p);
    dot.renderOrder = 999;
    drawing.group.add(dot);
    drawLayout();
  }
  function finishDraw() {
    if (!drawing) return;
    const d = drawing;
    setDrawing(null);
    post({ type: 'drawn', kind: d.kind, pts: d.pts.map((p) => [p.x, -p.z]) });
  }
  renderer.domElement.addEventListener('dblclick', () => { if (drawing) finishDraw(); });

  // Colocar algo nuevo (ED.2): una diana naranja sigue al puntero por el
  // suelo y el toque dice dónde va.
  let placing = false;
  let placeGhost = null;
  function setPlacing(on) {
    placing = on;
    renderer.domElement.style.cursor = on ? 'crosshair' : '';
    if (on && !placeGhost) {
      placeGhost = new THREE.Group();
      const m = new THREE.MeshBasicMaterial({ color: 0xe8963f, transparent: true, opacity: 0.85, depthTest: false });
      const ring = new THREE.Mesh(new THREE.RingGeometry(0.28, 0.34, 40), m);
      ring.rotation.x = -Math.PI / 2;
      placeGhost.add(ring);
      for (const r of [0, Math.PI / 2]) {
        const bar = new THREE.Mesh(new THREE.PlaneGeometry(0.5, 0.04), m);
        bar.rotation.set(-Math.PI / 2, 0, r);
        placeGhost.add(bar);
      }
      placeGhost.renderOrder = 12;
      placeGhost.traverse((o) => (o.renderOrder = 12));
      placeGhost.visible = false;
      scene.add(placeGhost);
    }
    if (placeGhost && !on) placeGhost.visible = false;
  }
  const ray = new THREE.Raycaster();

  function rayAt(e) {
    const { w, h } = size();
    ray.setFromCamera(new THREE.Vector2((e.clientX / w) * 2 - 1, -(e.clientY / h) * 2 + 1), cam);
    return ray;
  }

  function onPlane(e, y) {
    const plane = new THREE.Plane(new THREE.Vector3(0, 1, 0), -y);
    const p = new THREE.Vector3();
    return rayAt(e).ray.intersectPlane(plane, p) ? p : null;
  }

  // ── Navegar como Unreal (F6.22.6) ─────────────────────────────────────
  // Con el botón derecho pulsado, el ratón mira y W A S D mueven (Q y E
  // bajan y suben; la rueda cambia la velocidad). Al soltar, la órbita
  // sigue desde donde se quedó.
  let navMode = 'unreal';
  let fly = null;
  let flySpeed = 3;
  const keys = new Set();
  renderer.domElement.addEventListener('contextmenu', (e) => e.preventDefault());
  window.addEventListener('keydown', (e) => {
    if (fly) { keys.add(e.code); e.preventDefault(); return; }
    // Atajos del editor (ED.2): los resuelve la app.
    const cmd = e.metaKey || e.ctrlKey;
    let key = null;
    if (e.code === 'Escape') key = 'escape';
    else if (drawing && (e.code === 'Enter' || e.code === 'NumpadEnter')) { e.preventDefault(); finishDraw(); return; }
    else if (!cmd && (e.code === 'Delete' || e.code === 'Backspace')) key = 'delete';
    else if (cmd && e.code === 'KeyD') key = 'duplicate';
    else if (cmd && e.code === 'KeyZ') key = e.shiftKey ? 'redo' : 'undo';
    // Plano a plano y entornos del estudio (ST.1, ST.4).
    else if (!cmd && e.shiftKey && e.code === 'ArrowRight') key = 'nextScene';
    else if (!cmd && e.shiftKey && e.code === 'ArrowLeft') key = 'prevScene';
    else if (!cmd && e.code === 'ArrowRight') key = 'next';
    else if (!cmd && e.code === 'ArrowLeft') key = 'prev';
    else if (!cmd && /^Digit[12]$/.test(e.code)) key = 'workspace' + e.code.slice(5);
    else if (!cmd && !e.altKey && /^Key[QWER]$/.test(e.code)) {
      const mode = { KeyQ: 'select', KeyW: 'move', KeyE: 'rotate', KeyR: 'scale' }[e.code];
      e.preventDefault();
      setGizmoMode(mode);
      post({ type: 'gizmo', mode });
      return;
    }
    if (!key) return;
    e.preventDefault();
    post({ type: 'key', key });
  });
  window.addEventListener('keyup', (e) => keys.delete(e.code));
  window.addEventListener('blur', () => keys.clear());
  renderer.domElement.addEventListener('wheel', (e) => {
    if (!fly) return;
    e.preventDefault();
    e.stopImmediatePropagation();
    flySpeed = Math.min(Math.max(flySpeed * (e.deltaY < 0 ? 1.25 : 0.8), 0.3), 40);
  }, { capture: true, passive: false });

  function startFly(e) {
    const euler = new THREE.Euler().setFromQuaternion(cam.quaternion, 'YXZ');
    fly = { yaw: euler.y, pitch: euler.x, last: performance.now(),
      dist: Math.max(cam.position.distanceTo(controls.target), 2) };
    controls.enabled = false;
    renderer.domElement.setPointerCapture(e.pointerId);
    renderer.domElement.focus();
  }

  function endFly() {
    const dir = new THREE.Vector3();
    cam.getWorldDirection(dir);
    controls.target.copy(cam.position).add(dir.multiplyScalar(fly.dist));
    fly = null;
    keys.clear();
    controls.enabled = true;
    controls.update();
  }

  function stepFly(now) {
    const dt = Math.min((now - fly.last) / 1000, 0.1);
    fly.last = now;
    const fwd = new THREE.Vector3();
    cam.getWorldDirection(fwd);
    const right = new THREE.Vector3().crossVectors(fwd, cam.up).normalize();
    const move = new THREE.Vector3();
    if (keys.has('KeyW')) move.add(fwd);
    if (keys.has('KeyS')) move.sub(fwd);
    if (keys.has('KeyD')) move.add(right);
    if (keys.has('KeyA')) move.sub(right);
    if (keys.has('KeyE')) move.y += 1;
    if (keys.has('KeyQ')) move.y -= 1;
    if (move.lengthSq() > 0) {
      const fast = keys.has('ShiftLeft') || keys.has('ShiftRight') ? 3 : 1;
      cam.position.add(move.normalize().multiplyScalar(flySpeed * fast * dt));
    }
  }

  renderer.domElement.addEventListener('pointermove', (e) => {
    if (!fly || fly.keysOnly) return;
    e.stopImmediatePropagation();
    fly.yaw -= e.movementX * 0.0035;
    fly.pitch = Math.min(Math.max(fly.pitch - e.movementY * 0.0035, -1.5), 1.5);
    cam.quaternion.setFromEuler(new THREE.Euler(fly.pitch, fly.yaw, 0, 'YXZ'));
  }, true);

  renderer.domElement.addEventListener('pointerup', (e) => {
    if (fly && !fly.keysOnly && e.button === 2) {
      e.stopImmediatePropagation();
      endFly();
      // Por la cámara del plano: la cámara se queda donde se ha volado.
      if (camView) poseNow();
    }
  }, true);

  // El pincel del terreno (AM.7) en el 3D: arrastrar sobre el terreno lo
  // trabaja; cada tramo de pasada va a la app en metros de la planta.
  let brushing = false, brushDrag = null;
  const terrainMeshes = [];
  function terrainAt(e) {
    const hit = rayAt(e).intersectObjects(terrainMeshes, false)[0];
    return hit ? hit.point : null;
  }
  renderer.domElement.addEventListener('pointerdown', (e) => {
    if (!brushing || e.button !== 0) return;
    const p = terrainAt(e);
    if (!p) return;
    e.stopImmediatePropagation();
    controls.enabled = false;
    brushDrag = { last: p };
    post({ type: 'brush', x: p.x, y: -p.z, start: true });
  }, true);
  renderer.domElement.addEventListener('pointermove', (e) => {
    if (!brushDrag) return;
    e.stopImmediatePropagation();
    const p = terrainAt(e);
    if (!p || p.distanceTo(brushDrag.last) < 0.4) return;
    brushDrag.last = p;
    post({ type: 'brush', x: p.x, y: -p.z });
  }, true);
  renderer.domElement.addEventListener('pointerup', (e) => {
    if (!brushDrag) return;
    e.stopImmediatePropagation();
    brushDrag = null;
    controls.enabled = true;
    post({ type: 'brushEnd' });
  }, true);

  renderer.domElement.addEventListener('pointerdown', (e) => {
    const { w } = size();
    const x = e.clientX, y = e.clientY;
    if (navMode === 'unreal' && e.button === 2 && cam === camP) {
      e.stopImmediatePropagation();
      startFly(e);
      return;
    }
    const cx = w - M - CUBE, cy = M;
    if (!camView && x >= cx && x <= cx + CUBE && y >= cy && y <= cy + CUBE) {
      e.stopImmediatePropagation();
      const r = new THREE.Raycaster();
      r.setFromCamera(new THREE.Vector2(((x - cx) / CUBE) * 2 - 1, -((y - cy) / CUBE) * 2 + 1), cubeCam);
      const hit = r.intersectObject(cubeMesh)[0];
      if (hit) setView(['right', 'left', 'top', 'top', 'front', 'back'][hit.face.materialIndex]);
      return;
    }
    down = { x, y };
    // Colocando algo nuevo (ED.2) o dibujando: el toque es para eso.
    if (placing || drawing) return;
    // ¿Empieza un arrastre? Un vértice, el aro o la flecha, el asa de
    // puntería, o lo ya seleccionado.
    const vHit = vtx && rayAt(e).intersectObjects(vtx.handles, false)[0];
    const gHit = !vHit && gizmo && rayAt(e).intersectObject(gizmo, true).find((h) => h.object.userData.gizmo);
    if (vHit) {
      const at = onPlane(e, vtx.z);
      if (at) drag = { mode: 'vertex', target: vHit.object, plane: vtx.z, start: at.clone(), last: at, alt: e.altKey };
    } else if (gHit) {
      const t = gizmo.userData.target, g = gizmo.userData;
      const kind = gHit.object.userData.gizmo;
      if (kind === 'rotate') {
        const at = onPlane(e, g.ringY);
        if (at) drag = { mode: 'rotate', target: t, plane: g.ringY, last: angleAround(at, g.center), total: 0, applied: 0 };
      } else if (kind === 'plane') {
        // El cuadrado amarillo: libre por el suelo.
        const at = onPlane(e, g.center.y);
        if (at) drag = { mode: 'move', target: t, plane: g.center.y, start: at.clone(), last: at };
      } else if (kind === 'axis') {
        // Mover por un eje: x (rojo) o el fondo de la planta (verde).
        const at = onPlane(e, g.center.y);
        if (at) drag = { mode: 'axis', target: t, axis: gHit.object.userData.axis.clone(), plane: g.center.y, start: at.clone(), total: 0, applied: 0 };
      } else if (kind === 'scale') {
        const axis = gHit.object.userData.axis;
        const n = new THREE.Vector3();
        cam.getWorldDirection(n);
        n.y = 0;
        if (n.lengthSq() < 1e-6) n.set(0, 0, 1);
        const vplane = new THREE.Plane().setFromNormalAndCoplanarPoint(n.normalize(), g.center);
        const at = axis === 'up'
          ? rayAt(e).ray.intersectPlane(vplane, new THREE.Vector3())
          : onPlane(e, g.center.y);
        if (at) {
          drag = {
            mode: 'scale', target: t, axis, dir: gHit.object.userData.dir, vplane,
            plane: g.center.y, start: at.clone(), sx: e.clientX,
            half: g.half, scale0: t.scale.clone(), k: [1, 1, 1],
          };
        }
      } else {
        const n = new THREE.Vector3();
        cam.getWorldDirection(n);
        n.y = 0;
        if (n.lengthSq() < 1e-6) n.set(0, 0, 1);
        const vplane = new THREE.Plane().setFromNormalAndCoplanarPoint(n.normalize(), g.center);
        const p = rayAt(e).ray.intersectPlane(vplane, new THREE.Vector3());
        if (p) drag = { mode: 'lift', target: t, vplane, lastY: p.y, total: 0 };
      }
    } else if (aimHandle && rayAt(e).intersectObject(aimHandle).length) {
      const at = onPlane(e, aimHandle.position.y);
      if (at) drag = { mode: 'aim', target: aimHandle, plane: aimHandle.position.y, last: at };
    } else if (selectedId) {
      const hit = rayAt(e).intersectObjects(picks, true).find((i) => idOf(i.object) === selectedId && visible(i.object));
      const target = hit && picks.find((o) => o.userData.id === selectedId);
      if (target && target.userData.movable && gizmoMode !== 'select' && gizmoMode !== 'scale') {
        const y0 = target.userData.dragY !== undefined ? target.userData.dragY : 0;
        const at = onPlane(e, y0);
        if (at) drag = { mode: 'move', target, plane: y0, start: at.clone(), last: at };
      }
    }
    if (drag) {
      e.stopImmediatePropagation();
      controls.enabled = false;
      renderer.domElement.setPointerCapture(e.pointerId);
      if (gHit) dimGizmoBut(gHit.object.userData);
    }
  }, true);

  // ── Lo que cambia, junto al cursor (UI.7) ───────────────────────────────
  const hud = document.createElement('div');
  Object.assign(hud.style, {
    position: 'fixed', pointerEvents: 'none', display: 'none', zIndex: 20,
    background: 'rgba(16,18,20,0.88)', color: '#fff', font: '600 12px -apple-system, sans-serif',
    padding: '3px 7px', borderRadius: '5px', whiteSpace: 'nowrap',
  });
  document.body.appendChild(hud);
  const num = (v) => v.toFixed(2).replace('.', ',');
  const signed = (v) => (v >= 0 ? '+' : '−') + num(Math.abs(v));
  function hudText(d) {
    switch (d.mode) {
      case 'axis':
        return (d.axis.x !== 0 ? 'X ' : 'Y ') + signed(d.applied) + ' m';
      case 'move':
        if (!d.start || !d.last) return '';
        return 'X ' + signed(snapTo(d.last.x - d.start.x, snap.move)) + ' m · Y ' + signed(-snapTo(d.last.z - d.start.z, snap.move)) + ' m';
      case 'rotate':
        return 'Giro ' + (d.applied <= 0 ? '+' : '−') + Math.round(Math.abs(d.applied) * 180 / Math.PI) + '°';
      case 'lift':
        return 'Z ' + signed(d.total) + ' m';
      case 'scale': {
        const name = { x: 'Ancho', z: 'Fondo', up: 'Alto', all: 'Escala' }[d.axis] || 'Escala';
        const k = d.axis === 'x' ? d.k[0] : d.axis === 'up' ? d.k[1] : d.axis === 'z' ? d.k[2] : d.k[0];
        return name + ' ×' + num(k);
      }
    }
    return '';
  }
  function showHud(e) {
    const text = drag ? hudText(drag) : '';
    if (!text) { hud.style.display = 'none'; return; }
    hud.textContent = text;
    hud.style.left = (e.clientX + 16) + 'px';
    hud.style.top = (e.clientY + 14) + 'px';
    hud.style.display = 'block';
  }
  // Mientras se arrastra un eje, los demás se apagan.
  function dimGizmoBut(data) {
    if (!gizmo) return;
    gizmo.traverse((o) => {
      const m = o.material;
      if (!m || m.visible === false || !o.userData.gizmo) return;
      const same = o.userData.gizmo === data.gizmo && o.userData.axis === data.axis;
      m.opacity = same ? 1 : 0.22;
    });
  }

  renderer.domElement.addEventListener('pointermove', (e) => {
    if (drag) requestAnimationFrame(() => showHud(e));
    if (drawing && drawing.pts.length) {
      drawing.cursor = onPlane(e, 0);
      drawLayout();
    }
    if (placing && placeGhost) {
      const p = onPlane(e, 0);
      placeGhost.visible = !!p;
      if (p) placeGhost.position.set(p.x, 0.01, p.z);
    }
    if (!drag) return;
    if (drag.mode === 'lift') {
      const p = rayAt(e).ray.intersectPlane(drag.vplane, new THREE.Vector3());
      if (!p) return;
      const d = p.y - drag.lastY;
      drag.lastY = p.y;
      drag.total += d;
      drag.target.position.y += d;
      if (gizmo) gizmo.position.y += d;
      if (selectedBox) selectedBox.update();
      return;
    }
    if (drag.mode === 'rotate') {
      const at = onPlane(e, drag.plane);
      if (!at) return;
      const a = angleAround(at, gizmo.userData.center);
      let d = a - drag.last;
      if (d > Math.PI) d -= 2 * Math.PI;
      if (d < -Math.PI) d += 2 * Math.PI;
      drag.last = a;
      drag.total += d;
      const want = snapTo(drag.total, snap.rotate * Math.PI / 180);
      drag.target.rotateOnWorldAxis(UP, want - drag.applied);
      drag.applied = want;
      if (selectedBox) selectedBox.update();
      return;
    }
    if (drag.mode === 'axis') {
      const at = onPlane(e, drag.plane);
      if (!at) return;
      drag.total = at.clone().sub(drag.start).dot(drag.axis);
      const want = snapTo(drag.total, snap.move);
      const step = drag.axis.clone().multiplyScalar(want - drag.applied);
      drag.applied = want;
      drag.target.position.add(step);
      if (gizmo) {
        gizmo.position.add(step);
        gizmo.userData.center.add(step);
      }
      if (selectedBox) selectedBox.update();
      return;
    }
    if (drag.mode === 'scale') {
      let k;
      if (drag.axis === 'all') {
        k = 1 + (e.clientX - drag.sx) / 200;
      } else if (drag.axis === 'up') {
        const p = rayAt(e).ray.intersectPlane(drag.vplane, new THREE.Vector3());
        if (!p) return;
        k = 1 + (p.y - drag.start.y) / Math.max(0.05, drag.half[1] * 2);
      } else {
        const at = onPlane(e, drag.plane);
        if (!at) return;
        const i = drag.axis === 'x' ? 0 : 2;
        k = 1 + at.clone().sub(drag.start).dot(drag.dir) / Math.max(0.05, drag.half[i]);
      }
      k = Math.max(0.05, snap.scale > 0 ? Math.max(snap.scale, snapTo(k, snap.scale)) : k);
      drag.k = drag.axis === 'all' ? [k, k, k] : drag.axis === 'x' ? [k, 1, 1] : drag.axis === 'up' ? [1, k, 1] : [1, 1, k];
      drag.target.scale.set(drag.scale0.x * drag.k[0], drag.scale0.y * drag.k[1], drag.scale0.z * drag.k[2]);
      if (selectedBox) selectedBox.update();
      return;
    }
    const at = onPlane(e, drag.plane);
    if (!at) return;
    const d = at.clone().sub(drag.last);
    drag.last = at;
    drag.target.position.add(new THREE.Vector3(d.x, 0, d.z));
    if (drag.mode === 'move' && gizmo) {
      gizmo.position.add(new THREE.Vector3(d.x, 0, d.z));
      gizmo.userData.center.add(new THREE.Vector3(d.x, 0, d.z));
    }
    if (drag.mode === 'vertex') vtxLayout(drag.target);
    if (drag.mode === 'aim' && aimHandle.userData.line) {
      const pos = aimHandle.userData.line.geometry.attributes.position;
      pos.setXYZ(1, aimHandle.position.x, aimHandle.position.y, aimHandle.position.z);
      pos.needsUpdate = true;
    }
    if (selectedBox) selectedBox.update();
  });

  renderer.domElement.addEventListener('pointerup', (e) => {
    hud.style.display = 'none';
    if (drag) {
      const d = drag;
      drag = null;
      down = null;
      controls.enabled = true;
      if (d.mode === 'move') {
        const dx = d.last.x - d.start.x, dz = d.last.z - d.start.z;
        const sdx = snapTo(dx, snap.move), sdz = snapTo(dz, snap.move);
        if (Math.hypot(sdx, sdz) > 0.01) post({ type: 'move', id: selectedId, dx: sdx, dy: -sdz });
      } else if (d.mode === 'rotate') {
        // En planta el giro va al revés que en three (y hacia el fondo).
        if (Math.abs(d.applied) > 0.002) post({ type: 'rotate', id: selectedId, deg: -d.applied * 180 / Math.PI });
      } else if (d.mode === 'axis') {
        const m = d.axis.clone().multiplyScalar(d.applied);
        if (Math.abs(d.applied) > 0.005) post({ type: 'move', id: selectedId, dx: m.x, dy: -m.z });
      } else if (d.mode === 'scale') {
        // Ancho (x local), alto y fondo (z local): la app lo pasa a medidas.
        const [kx, ky, kz] = d.k;
        if (Math.abs(kx - 1) + Math.abs(ky - 1) + Math.abs(kz - 1) > 0.005) {
          post({ type: 'scale', id: selectedId, sx: kx, sy: kz, sz: ky });
        } else {
          d.target.scale.copy(d.scale0);
        }
      } else if (d.mode === 'lift') {
        if (Math.abs(d.total) > 0.005) post({ type: 'lift', id: selectedId, dz: d.total });
      } else if (d.mode === 'vertex') {
        const h = d.target, moved = d.last.distanceTo(d.start) > 0.01;
        if (!moved && d.alt && !h.userData.mid) {
          // Alt y toque: se quita ese vértice.
          post({ type: 'vertexRemove', id: vtx.id, i: h.userData.i });
        } else if (moved) {
          post({ type: 'vertex', id: vtx.id, i: h.userData.i, insert: !!h.userData.mid, x: h.position.x, y: -h.position.z });
        }
      } else {
        const p = aimHandle.position;
        post({ type: 'aim', id: selectedId, x: p.x, y: -p.z, z: p.y });
      }
      return;
    }
    if (!down) return;
    const moved = Math.hypot(e.clientX - down.x, e.clientY - down.y);
    down = null;
    if (moved > 5) return;
    if (drawing) {
      drawClick(e);
      return;
    }
    if (placing) {
      const p = onPlane(e, 0);
      if (p) post({ type: 'place', x: p.x, y: -p.z });
      return;
    }
    if (measuring) {
      measureAt(e);
      return;
    }
    // Lo pequeño que se mueve (un foco bajo su truss) gana a lo que tapa.
    const hits = rayAt(e).intersectObjects(picks, true).filter((i) => idOf(i.object) && visible(i.object));
    const hit = hits.find((i) => movableOf(i.object)) || hits[0];
    const id = hit ? idOf(hit.object) : null;
    highlight(id);
    post({ type: 'select', id });
  });

  // ── La cámara del plano en la mano (ST.4) ──────────────────────────────
  // Mirando por una cámara, el visor es su visor: arrastrar mira (como una
  // cabeza de trípode), W A S D Q E la mueven, la rueda avanza y, en el
  // iPad, dos dedos la desplazan y pellizcar avanza. Al soltar, la nueva
  // posición va a la app, que mueve la cámara de la planta.
  let look = null;
  const touches = new Map();
  let poseTimer = null;

  function poseNow() {
    if (!camView) return;
    const f = new THREE.Vector3();
    cam.getWorldDirection(f);
    post({
      type: 'camPose',
      id: camView.id,
      x: cam.position.x,
      y: -cam.position.z,
      h: cam.position.y - camView.z0,
      yawDeg: Math.atan2(f.x, -f.z) * 180 / Math.PI,
      tiltDeg: Math.asin(clamp(f.y, -1, 1)) * 180 / Math.PI,
    });
  }

  // Grabar un movimiento (ST.4): mientras se graba, la pose de la cámara
  // quince veces por segundo; al parar, la toma va a la app. «Ver la toma»
  // la repite en el visor.
  let rec = null, play = null;
  function poseSample(t) {
    const f = new THREE.Vector3();
    cam.getWorldDirection(f);
    return [
      +t.toFixed(3), cam.position.x, -cam.position.z, cam.position.y - camView.z0,
      Math.atan2(f.x, -f.z) * 180 / Math.PI, Math.asin(clamp(f.y, -1, 1)) * 180 / Math.PI,
    ];
  }
  function setRecording(on) {
    if (on && camView) {
      play = null;
      rec = { t0: performance.now(), id: camView.id, s: [], next: 0 };
      return;
    }
    if (!rec) return;
    const r = rec;
    rec = null;
    if (camView && camView.id === r.id) r.s.push(poseSample((performance.now() - r.t0) / 1000));
    post({ type: 'camMove', id: r.id, samples: r.s });
  }
  function stepRecording(now) {
    if (!rec) return;
    if (!camView || camView.id !== rec.id) { setRecording(false); return; }
    const t = (now - rec.t0) / 1000;
    if (t >= rec.next && rec.s.length < 1800) {
      rec.s.push(poseSample(t));
      rec.next = t + 1 / 15;
    }
  }
  function setPlaying(o) {
    play = o && camView && Array.isArray(o.samples) && o.samples.length > 1
      ? { s: o.samples, t0: performance.now() }
      : null;
    if (play) { rec = null; look = null; }
  }
  function stepPlaying(now) {
    if (!play || !camView) { play = null; return; }
    const t = (now - play.t0) / 1000, s = play.s;
    let i = 0;
    while (i < s.length - 2 && s[i + 1][0] < t) i++;
    const a = s[i], b = s[i + 1];
    const k = clamp((t - a[0]) / Math.max(b[0] - a[0], 1e-3), 0, 1);
    const L = (j) => a[j] + (b[j] - a[j]) * k;
    let dy = b[4] - a[4];
    if (dy > 180) dy -= 360;
    if (dy < -180) dy += 360;
    const yaw = (a[4] + dy * k) * Math.PI / 180, tilt = L(5) * Math.PI / 180;
    cam.position.set(L(1), camView.z0 + L(3), -L(2));
    cam.quaternion.setFromEuler(new THREE.Euler(tilt, -yaw, 0, 'YXZ'));
    aimTarget();
    if (t >= s[s.length - 1][0]) { play = null; post({ type: 'played' }); }
  }

  function poseSoon() {
    clearTimeout(poseTimer);
    poseTimer = setTimeout(poseNow, 280);
  }

  function aimTarget() {
    const f = new THREE.Vector3();
    cam.getWorldDirection(f);
    controls.target.copy(cam.position).add(f.multiplyScalar(5));
  }

  function pilotMove(v) {
    cam.position.add(v);
    controls.target.add(v);
    poseSoon();
  }

  renderer.domElement.addEventListener('pointerdown', (e) => {
    if (!camView) return;
    touches.set(e.pointerId, { x: e.clientX, y: e.clientY });
    if (touches.size === 2) {
      // Dos dedos: desplazar y avanzar, no mirar.
      const [a, b] = [...touches.values()];
      look = { two: true, mid: { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 }, dist: Math.hypot(a.x - b.x, a.y - b.y), moved: false };
      controls.enabled = false;
      return;
    }
    if (e.button !== 0 || placing || drawing || measuring || brushing || fly) return;
    const euler = new THREE.Euler().setFromQuaternion(cam.quaternion, 'YXZ');
    look = { x: e.clientX, y: e.clientY, yaw: euler.y, pitch: euler.x, moved: false };
    controls.enabled = false;
  }, true);

  renderer.domElement.addEventListener('pointermove', (e) => {
    if (touches.has(e.pointerId)) touches.set(e.pointerId, { x: e.clientX, y: e.clientY });
    if (!look || !camView) return;
    if (look.two) {
      if (touches.size < 2) return;
      const [a, b] = [...touches.values()];
      const mid = { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 };
      const dist = Math.hypot(a.x - b.x, a.y - b.y);
      const f = new THREE.Vector3();
      cam.getWorldDirection(f);
      const right = new THREE.Vector3().crossVectors(f, UP).normalize();
      const v = new THREE.Vector3()
        .addScaledVector(right, -(mid.x - look.mid.x) * 0.01)
        .addScaledVector(UP, (mid.y - look.mid.y) * 0.01)
        .addScaledVector(f, (dist - look.dist) * 0.015);
      look.mid = mid;
      look.dist = dist;
      look.moved = true;
      pilotMove(v);
      return;
    }
    const dx = e.clientX - look.x, dy = e.clientY - look.y;
    if (!look.moved && Math.hypot(dx, dy) < 4) return;
    look.moved = true;
    // Como una cabeza de trípode: a la derecha gira a la derecha y hacia
    // arriba mira arriba (igual que el vuelo con el botón derecho).
    const k = (camP.fov * Math.PI / 180) / Math.max(size().h, 1);
    const yaw = look.yaw - dx * k, pitch = clamp(look.pitch - dy * k, -1.5, 1.5);
    cam.quaternion.setFromEuler(new THREE.Euler(pitch, yaw, 0, 'YXZ'));
    aimTarget();
  }, true);

  function endLook(e) {
    touches.delete(e.pointerId);
    if (!look) return;
    if (look.two && touches.size > 0) return;
    const moved = look.moved;
    look = null;
    controls.enabled = true;
    if (moved) {
      down = null;
      clearTimeout(poseTimer);
      poseNow();
    }
  }
  renderer.domElement.addEventListener('pointerup', endLook, true);
  renderer.domElement.addEventListener('pointercancel', endLook, true);

  renderer.domElement.addEventListener('wheel', (e) => {
    if (!camView || fly) return;
    e.preventDefault();
    e.stopImmediatePropagation();
    // Por la cámara (UI.13), como un dolly: dos dedos adelante y atrás y a
    // los lados; con Mayús, arriba y abajo. La rueda del ratón, adelante.
    const f = new THREE.Vector3();
    cam.getWorldDirection(f);
    const ahead = new THREE.Vector3(f.x, 0, f.z);
    if (ahead.lengthSq() < 1e-6) ahead.copy(f);
    ahead.normalize();
    const right = new THREE.Vector3().crossVectors(ahead, UP).normalize();
    const k = e.deltaMode === 1 ? 0.06 : 0.004;
    const v = new THREE.Vector3();
    if (walkKey(e)) {
      // Cmd (Alt en Windows) + dos dedos: andar hacia donde van los dedos.
      const g = fingers(e);
      v.addScaledVector(ahead, g.up * k).addScaledVector(right, g.right * k);
      pilotMove(v);
      return;
    }
    if (e.shiftKey) v.addScaledVector(UP, -e.deltaY * k);
    else v.addScaledVector(ahead, -e.deltaY * k);
    v.addScaledVector(right, e.deltaX * k);
    pilotMove(v);
  }, { capture: true, passive: false });

  // Cmd + dos dedos en el Mac, Alt + dos dedos en Windows (allí Ctrl +
  // rueda es el pellizco): andar por el set.
  function walkKey(e) {
    return (e.metaKey || e.altKey) && !e.ctrlKey;
  }
  // Hacia dónde se mueven los dedos (arriba y a la derecha, positivos), con
  // el desplazamiento natural del Mac o sin él.
  function fingers(e) {
    const natural = e.webkitDirectionInvertedFromDevice === true;
    return natural
      ? { up: e.deltaY, right: -e.deltaX }
      : { up: -e.deltaY, right: e.deltaX };
  }

  // El trackpad del Mac (UI.10): dos dedos giran alrededor del punto que se
  // mira, con Mayús desplazan, y el pellizco acerca. La rueda del ratón
  // sigue acercando como siempre (la lleva OrbitControls).
  function isTrackpad(e) {
    if (e.ctrlKey) return true; // el pellizco llega como rueda con Ctrl
    if (e.deltaMode !== 0) return false;
    if (e.deltaX !== 0) return true;
    const w = e.wheelDeltaY;
    if (typeof w === 'number' && w !== 0) return Math.abs(w) % 120 !== 0;
    return !Number.isInteger(e.deltaY);
  }
  // Acerca (k < 1) o aleja (k > 1) hacia el punto que se mira.
  function pinchZoom(k) {
    if (!Number.isFinite(k) || k <= 0) return;
    const target = controls.target;
    if (cam.isOrthographicCamera) {
      cam.zoom = Math.min(Math.max(cam.zoom / k, 0.05), 200);
      cam.updateProjectionMatrix();
    } else {
      const offset = cam.position.clone().sub(target);
      const d = Math.min(Math.max(offset.length() * k, 0.3), 1500);
      cam.position.copy(target).add(offset.setLength(d));
    }
    controls.update();
  }
  // En WebKit (la app del Mac) el pellizco no llega como rueda: llega como
  // gesto, con la escala acumulada desde que se posan los dedos.
  let gestureScale = 1;
  // Si la app ya manda el pellizco (iris.pinch), el gesto de WebKit no
  // vuelve a acercar.
  let hostPinchAt = 0;
  const onGesture = (e) => {
    if (camView || fly || !controls.enabled) return;
    if (performance.now() - hostPinchAt < 400) {
      e.preventDefault();
      return;
    }
    e.preventDefault();
    e.stopImmediatePropagation();
    if (e.type === 'gesturestart') {
      gestureScale = 1;
      return;
    }
    const scale = e.scale || 1;
    pinchZoom(gestureScale / scale);
    gestureScale = scale;
  };
  for (const type of ['gesturestart', 'gesturechange', 'gestureend']) {
    renderer.domElement.addEventListener(type, onGesture, { capture: true, passive: false });
    document.addEventListener(type, (e) => e.preventDefault(), { passive: false });
  }
  const orbitSpin = new THREE.Spherical();
  renderer.domElement.addEventListener('wheel', (e) => {
    if (camView || fly || !controls.enabled) return;
    if (!isTrackpad(e) && !walkKey(e)) return;
    e.preventDefault();
    e.stopImmediatePropagation();
    const target = controls.target;
    const offset = cam.position.clone().sub(target);
    if (walkKey(e)) {
      // Cmd (Alt) + dos dedos: andar a ras de suelo hacia donde van los
      // dedos, sin girar la vista (la vista y lo que mira, juntos).
      const f = new THREE.Vector3();
      cam.getWorldDirection(f);
      const ahead = new THREE.Vector3(f.x, 0, f.z);
      if (ahead.lengthSq() < 1e-6) ahead.set(0, 0, -1);
      ahead.normalize();
      const side = new THREE.Vector3().crossVectors(ahead, UP).normalize();
      const k = (e.deltaMode === 1 ? 15 : 1) * clamp(offset.length() * 0.0015, 0.004, 0.05);
      const g = fingers(e);
      const move = ahead.multiplyScalar(g.up * k).add(side.multiplyScalar(g.right * k));
      cam.position.add(move);
      target.add(move);
    } else if (e.ctrlKey) {
      // Pellizco (en Chrome llega como rueda con Ctrl): hacia fuera acerca.
      pinchZoom(Math.exp(e.deltaY * 0.01));
    } else if (e.shiftKey) {
      // Mayús + dos dedos: desplazar la vista.
      const h = renderer.domElement.clientHeight || 1;
      const span = cam.isOrthographicCamera
        ? (cam.top - cam.bottom) / cam.zoom
        : 2 * offset.length() * Math.tan((cam.fov * Math.PI / 180) / 2);
      const perPx = span / h;
      const right = new THREE.Vector3().setFromMatrixColumn(cam.matrix, 0);
      const up = new THREE.Vector3().setFromMatrixColumn(cam.matrix, 1);
      const move = right.multiplyScalar(e.deltaX * perPx)
        .add(up.multiplyScalar(-e.deltaY * perPx));
      cam.position.add(move);
      target.add(move);
    } else {
      // Dos dedos: girar alrededor de lo que se mira.
      orbitSpin.setFromVector3(offset);
      orbitSpin.theta += e.deltaX * 0.006;
      orbitSpin.phi = Math.min(
        Math.max(orbitSpin.phi + e.deltaY * 0.006, 0.05),
        controls.maxPolarAngle,
      );
      orbitSpin.makeSafe();
      cam.position.copy(target).add(new THREE.Vector3().setFromSpherical(orbitSpin));
      cam.lookAt(target);
    }
    controls.update();
  }, { capture: true, passive: false });

  const PILOT_KEYS = ['KeyW', 'KeyA', 'KeyS', 'KeyD', 'KeyQ', 'KeyE'];
  window.addEventListener('keydown', (e) => {
    if (!camView || fly || e.metaKey || e.ctrlKey) return;
    if (!PILOT_KEYS.includes(e.code)) return;
    e.preventDefault();
    const euler = new THREE.Euler().setFromQuaternion(cam.quaternion, 'YXZ');
    fly = { yaw: euler.y, pitch: euler.x, last: performance.now(), dist: 5, keysOnly: true };
    controls.enabled = false;
    keys.add(e.code);
  }, true);
  window.addEventListener('keyup', (e) => {
    if (!fly || !fly.keysOnly) return;
    keys.delete(e.code);
    if ([...keys].some((k) => PILOT_KEYS.includes(k))) return;
    endFly();
    poseNow();
  }, true);

  function visible(o) {
    for (let p = o; p; p = p.parent) if (!p.visible) return false;
    return true;
  }

  function movableOf(o) {
    for (let p = o; p; p = p.parent) if (p.userData && p.userData.id) return !!p.userData.movable;
    return false;
  }

  function idOf(o) {
    for (let p = o; p; p = p.parent) if (p.userData && p.userData.id) return p.userData.id;
    return null;
  }

  function highlight(id) {
    selectedId = id;
    updateLabels();
    if (selectedBox) {
      scene.remove(selectedBox);
      selectedBox.geometry.dispose();
      selectedBox = null;
    }
    if (aimHandle) {
      scene.remove(aimHandle);
      if (aimHandle.userData.line) {
        scene.remove(aimHandle.userData.line);
        aimHandle.userData.line.geometry.dispose();
      }
      aimHandle.geometry.dispose();
      aimHandle = null;
    }
    if (gizmo) {
      scene.remove(gizmo);
      dispose(gizmo);
      gizmo = null;
    }
    if (!id) return;
    const target = picks.find((o) => o.userData.id === id);
    if (!target) return;
    selectedBox = new THREE.BoxHelper(target, 0xe8963f);
    scene.add(selectedBox);
    // Un foco lleva el asa de adónde apunta.
    if (target.userData.aim) {
      aimHandle = new THREE.Mesh(new THREE.SphereGeometry(0.18, 18, 12), new THREE.MeshBasicMaterial({ color: 0xe8963f }));
      aimHandle.position.copy(target.userData.aim);
      const line = new THREE.Line(
        new THREE.BufferGeometry().setFromPoints([target.position.clone(), target.userData.aim.clone()]),
        new THREE.LineDashedMaterial({ color: 0xe8963f, dashSize: 0.15, gapSize: 0.1 }),
      );
      line.computeLineDistances();
      aimHandle.userData.line = line;
      scene.add(aimHandle, line);
    }
    if (target.userData.movable || scalableIds.has(id)) addGizmo(target);
  }

  // Modelar en el 3D (ST.2): las puntas de la pared o los vértices del
  // forjado seleccionado, como asas. Los del centro de cada lado (más
  // pequeños) añaden un vértice. La app pega la punta al soltarla.
  let vtx = null;
  const vtxMat = new THREE.MeshBasicMaterial({ color: 0xe8963f, depthTest: false, transparent: true });
  const vtxMidMat = new THREE.MeshBasicMaterial({ color: 0xffffff, transparent: true, opacity: 0.75, depthTest: false });
  function setVertices(o) {
    if (vtx) {
      scene.remove(vtx.group);
      dispose(vtx.group);
      vtx = null;
    }
    if (!o || !o.pts || o.pts.length < 2) return;
    const group = new THREE.Group();
    const z = o.z || 0, handles = [], corners = [];
    o.pts.forEach((p, i) => {
      const m = new THREE.Mesh(new THREE.SphereGeometry(0.13, 16, 10), vtxMat);
      m.position.copy(V(p[0], p[1], z));
      m.renderOrder = 999;
      m.userData = { i, mid: false };
      group.add(m); handles.push(m); corners.push(m);
    });
    if (o.closed) {
      corners.forEach((a, i) => {
        const m = new THREE.Mesh(new THREE.SphereGeometry(0.08, 12, 8), vtxMidMat);
        m.renderOrder = 999;
        m.userData = { i, mid: true };
        group.add(m); handles.push(m);
      });
    }
    const line = new THREE.Line(new THREE.BufferGeometry(), new THREE.LineBasicMaterial({ color: 0xe8963f, depthTest: false, transparent: true }));
    line.renderOrder = 998;
    group.add(line);
    scene.add(group);
    vtx = { id: o.id, z, closed: !!o.closed, handles, corners, group, line };
    vtxLayout();
  }
  // Las asas, del mismo tamaño en pantalla esté cerca o lejos.
  function scaleVertices() {
    if (!vtx) return;
    const px = cam.isOrthographicCamera
      ? (cam.top - cam.bottom) / cam.zoom / Math.max(size().h, 1)
      : null;
    for (const hd of vtx.handles) {
      const world = px !== null
        ? px * 14
        : cam.position.distanceTo(hd.position) * Math.tan((cam.fov * Math.PI / 180) / 2) * 2 / Math.max(size().h, 1) * 14;
      hd.scale.setScalar(Math.max(world, 0.02) / 0.13);
    }
  }

  // La línea entre las puntas y los del centro de cada lado, tras mover una.
  function vtxLayout(dragging) {
    if (!vtx) return;
    const pts = vtx.corners.map((c) => c.position.clone());
    if (dragging && dragging.userData.mid) {
      pts.splice(dragging.userData.i + 1, 0, dragging.position.clone());
    }
    if (vtx.closed) pts.push(pts[0].clone());
    vtx.line.geometry.setFromPoints(pts);
    if (!vtx.closed) return;
    const n = vtx.corners.length;
    for (const h of vtx.handles) {
      if (!h.userData.mid || h === dragging) continue;
      const a = vtx.corners[h.userData.i].position, b = vtx.corners[(h.userData.i + 1) % n].position;
      h.position.copy(a).add(b).multiplyScalar(0.5);
    }
  }

  // Ángulo en planta (en contra de las agujas, con y hacia el fondo) de p
  // alrededor de c.
  function angleAround(p, c) { return Math.atan2(-(p.z - c.z), p.x - c.x); }

  function addGizmo(target) {
    target.updateWorldMatrix(true, true);
    const box = new THREE.Box3().setFromObject(target);
    if (box.isEmpty()) return;
    const c = box.getCenter(new THREE.Vector3()), s = box.getSize(new THREE.Vector3());
    const base = target.userData.dragY !== undefined ? target.userData.dragY : box.min.y;
    const flat = (color) => new THREE.MeshBasicMaterial({ color, depthTest: false, transparent: true, opacity: 0.95 });
    const pickMat = new THREE.MeshBasicMaterial({ visible: false });
    gizmo = new THREE.Group();
    gizmo.userData = { target, center: new THREE.Vector3(c.x, base, c.z), ringY: base + 0.03, half: [s.x / 2, s.y / 2, s.z / 2] };
    const mode = gizmoMode;
    if (mode === 'select') return;
    const movable = !!target.userData.movable;
    // El giro del objeto en planta: las asas de escalar van con él.
    const q = new THREE.Quaternion();
    target.getWorldQuaternion(q);
    const yaw = new THREE.Euler().setFromQuaternion(q, 'YXZ').y;
    const localX = new THREE.Vector3(1, 0, 0).applyAxisAngle(UP, yaw);
    const localZ = new THREE.Vector3(0, 0, 1).applyAxisAngle(UP, yaw);
    // Como en Unreal (UI.7): todo sale del centro de la pieza y mide lo
    // mismo se mire desde donde se mire (según lo lejos que esté la cámara).
    const O = new THREE.Vector3(c.x, c.y, c.z);
    const L = Math.min(6, Math.max(0.45, cam.position.distanceTo(O) * 0.14));
    const R = L * 0.045;
    gizmo.userData.center = O.clone();
    gizmo.userData.ringY = O.y;
    // Un eje: barra, punta (flecha o cubo) y una funda invisible para
    // acertar con el dedo.
    const axisMesh = (dir, color, tipKind, data) => {
      const mat = flat(color);
      const shaft = new THREE.Mesh(new THREE.CylinderGeometry(R, R, L, 10), mat);
      shaft.quaternion.setFromUnitVectors(UP, dir);
      shaft.position.copy(O).addScaledVector(dir, L / 2);
      const tip = tipKind === 'cone'
        ? new THREE.Mesh(new THREE.ConeGeometry(R * 3.4, R * 8, 16), mat)
        : new THREE.Mesh(new THREE.BoxGeometry(R * 5, R * 5, R * 5), mat);
      tip.quaternion.setFromUnitVectors(UP, dir);
      tip.position.copy(O).addScaledVector(dir, L + (tipKind === 'cone' ? R * 4 : 0));
      const grab = new THREE.Mesh(new THREE.CylinderGeometry(R * 5, R * 5, L * 1.15, 8), pickMat);
      grab.quaternion.copy(shaft.quaternion);
      grab.position.copy(O).addScaledVector(dir, L * 0.6);
      for (const m of [shaft, tip, grab]) {
        m.renderOrder = 12;
        Object.assign(m.userData, data);
        gizmo.add(m);
      }
    };
    // Un cuadrado de plano entre dos ejes (mover libre por el suelo).
    const planeSquare = (a, b, color, data) => {
      const q = L * 0.3;
      const geo = new THREE.PlaneGeometry(q, q);
      const m = new THREE.Mesh(geo, new THREE.MeshBasicMaterial({ color, depthTest: false, transparent: true, opacity: 0.45, side: THREE.DoubleSide }));
      const n = new THREE.Vector3().crossVectors(a, b).normalize();
      m.quaternion.setFromUnitVectors(new THREE.Vector3(0, 0, 1), n);
      m.position.copy(O).addScaledVector(a, q * 0.5 + L * 0.12).addScaledVector(b, q * 0.5 + L * 0.12);
      m.renderOrder = 12;
      Object.assign(m.userData, data);
      gizmo.add(m);
    };
    if (mode === 'move' && movable) {
      // X roja y fondo (Y de la planta) verde; Z azul para subir y bajar.
      axisMesh(new THREE.Vector3(1, 0, 0), 0xe0483e, 'cone', { gizmo: 'axis', axis: new THREE.Vector3(1, 0, 0) });
      axisMesh(new THREE.Vector3(0, 0, -1), 0x3fbf6a, 'cone', { gizmo: 'axis', axis: new THREE.Vector3(0, 0, -1) });
      if (target.userData.liftable) axisMesh(UP.clone(), 0x3d8bfd, 'cone', { gizmo: 'lift' });
      planeSquare(new THREE.Vector3(1, 0, 0), new THREE.Vector3(0, 0, -1), 0xf2c230, { gizmo: 'plane' });
      const dot = new THREE.Mesh(new THREE.SphereGeometry(R * 2.2, 12, 10), flat(0xf2f2f2));
      dot.position.copy(O);
      dot.renderOrder = 12;
      gizmo.add(dot);
    }
    if (mode === 'scale' && scalableIds.has(target.userData.id)) {
      // Ejes del objeto con cubos: ancho rojo, fondo verde, alto azul; el
      // cubo blanco del centro escala todo.
      axisMesh(localX, 0xe0483e, 'cube', { gizmo: 'scale', axis: 'x', dir: localX });
      axisMesh(localZ.clone().negate(), 0x3fbf6a, 'cube', { gizmo: 'scale', axis: 'z', dir: localZ.clone().negate() });
      axisMesh(UP.clone(), 0x3d8bfd, 'cube', { gizmo: 'scale', axis: 'up', dir: UP });
      const mid = new THREE.Mesh(new THREE.BoxGeometry(R * 6, R * 6, R * 6), flat(0xf2f2f2));
      const grab = new THREE.Mesh(new THREE.BoxGeometry(R * 10, R * 10, R * 10), pickMat);
      for (const m of [mid, grab]) {
        m.position.copy(O);
        m.renderOrder = 12;
        m.userData = { gizmo: 'scale', axis: 'all', dir: null };
        gizmo.add(m);
      }
    }
    if (mode !== 'all' && mode !== 'rotate') {
      scene.add(gizmo);
      return;
    }
    if (target.userData.rotatable) {
      // Con E, el aro en el centro como en Unreal; en libre, a ras de suelo
      // alrededor de la pieza, como siempre.
      const inCentre = mode === 'rotate';
      const r = inCentre ? L * 0.85 : Math.max(s.x, s.z) / 2 + 0.25;
      const thick = inCentre ? R * 0.9 : 0.03;
      const ringAt = inCentre ? O.y : base + 0.03;
      gizmo.userData.ringY = ringAt;
      const ring = new THREE.Mesh(new THREE.TorusGeometry(r, thick, 8, 72), flat(0x3d8bfd));
      // Más gordo e invisible: para acertar con el dedo.
      const grab = new THREE.Mesh(new THREE.TorusGeometry(r, Math.max(0.14, R * 4), 6, 48), pickMat);
      for (const m of [ring, grab]) {
        m.rotation.x = Math.PI / 2;
        m.position.set(c.x, ringAt, c.z);
        m.renderOrder = 11;
        m.userData.gizmo = 'rotate';
        gizmo.add(m);
      }
    }
    if (target.userData.liftable && mode === 'all') {
      const top = box.max.y + 0.2, len = 0.6;
      const mat = flat(0x3fbf6a);
      const shaft = new THREE.Mesh(new THREE.CylinderGeometry(0.025, 0.025, len, 10), mat);
      shaft.position.set(c.x, top + len / 2, c.z);
      const upTip = new THREE.Mesh(new THREE.ConeGeometry(0.08, 0.18, 14), mat);
      upTip.position.set(c.x, top + len + 0.09, c.z);
      const downTip = new THREE.Mesh(new THREE.ConeGeometry(0.08, 0.18, 14), mat);
      downTip.rotation.x = Math.PI;
      downTip.position.set(c.x, top - 0.09, c.z);
      const grab = new THREE.Mesh(new THREE.CylinderGeometry(0.16, 0.16, len + 0.4, 8), pickMat);
      grab.position.copy(shaft.position);
      for (const m of [shaft, upTip, downTip, grab]) {
        m.renderOrder = 11;
        m.userData.gizmo = 'lift';
        gizmo.add(m);
      }
    }
    scene.add(gizmo);
  }

  // ── Construcción ─────────────────────────────────────────────────────────
  function dispose(o) {
    o.traverse((c) => {
      if (c.geometry) c.geometry.dispose();
      if (c.material) {
        (Array.isArray(c.material) ? c.material : [c.material]).forEach((m) => {
          if (m.map) m.map.dispose();
          m.dispose();
        });
      }
    });
  }

  function cyl(p, q, r, mat) {
    const d = new THREE.Vector3().subVectors(q, p);
    const L = d.length();
    const m = new THREE.Mesh(new THREE.CylinderGeometry(r, r, L, 6, 1, true), mat);
    m.position.copy(p).addScaledVector(d, 0.5);
    m.quaternion.setFromUnitVectors(new THREE.Vector3(0, 1, 0), d.normalize());
    return m;
  }

  function cctColor(k) {
    const t = clamp(k, 1000, 40000) / 100;
    let r, g, b;
    if (t <= 66) {
      r = 255;
      g = 99.47 * Math.log(t) - 161.12;
      b = t <= 19 ? 0 : 138.52 * Math.log(t - 10) - 305.04;
    } else {
      r = 329.7 * Math.pow(t - 60, -0.1332);
      g = 288.12 * Math.pow(t - 60, -0.0755);
      b = 255;
    }
    return new THREE.Color(clamp(r, 0, 255) / 255, clamp(g, 0, 255) / 255, clamp(b, 0, 255) / 255);
  }

  // Un aparato en RGB alumbra con su color; si no, con su temperatura.
  // El haz en el aire (ST.3): la cáscara del cono se ve más cerca del
  // foco y por el centro, y se apaga hacia la punta y hacia los bordes,
  // como la luz que dispersa el humo. Más humo, más haz.
  function beamMaterial(col, opacity, len) {
    return new THREE.ShaderMaterial({
      uniforms: { color: { value: new THREE.Color(col) }, opacity: { value: opacity }, len: { value: Math.max(len, 0.01) } },
      vertexShader: `
        varying float vAlong;
        varying vec3 vN;
        varying vec3 vView;
        uniform float len;
        void main() {
          vAlong = clamp(-position.y / len, 0.0, 1.0);
          vec4 mv = modelViewMatrix * vec4(position, 1.0);
          vN = normalize(normalMatrix * normal);
          vView = normalize(-mv.xyz);
          gl_Position = projectionMatrix * mv;
        }`,
      fragmentShader: `
        uniform vec3 color;
        uniform float opacity;
        varying float vAlong;
        varying vec3 vN;
        varying vec3 vView;
        void main() {
          float edge = pow(abs(dot(normalize(vN), normalize(vView))), 1.6);
          float fall = pow(1.0 - vAlong, 1.4) * (0.35 + 0.65 * smoothstep(0.0, 0.08, vAlong));
          gl_FragColor = vec4(color * opacity * edge * fall * 2.2, 1.0);
        }`,
      transparent: true,
      blending: THREE.AdditiveBlending,
      depthWrite: false,
      side: THREE.DoubleSide,
      toneMapped: false,
    });
  }

  // Perfil IES (ST.3): la caída del haz cada 2,5° desde el eje se pinta
  // como la imagen que proyecta el foco. Hasta dónde llega (donde baja del
  // 2 %) es la apertura del foco; el borde lo da la curva, no la penumbra.
  const iesCache = new Map();
  function iesHalf(curve) {
    let last = 0;
    curve.forEach((v, k) => { if (v >= 0.02) last = k; });
    return clamp((last + 1) * 2.5, 5, 80) * Math.PI / 180;
  }
  function iesTexture(curve) {
    const key = curve.join(',');
    if (iesCache.has(key)) return iesCache.get(key);
    const half = iesHalf(curve), N = 128, c = document.createElement('canvas');
    c.width = c.height = N;
    const g = c.getContext('2d'), img = g.createImageData(N, N);
    for (let y = 0; y < N; y++) {
      for (let x = 0; x < N; x++) {
        const r = Math.hypot((x + 0.5) / N * 2 - 1, (y + 0.5) / N * 2 - 1);
        const deg = Math.atan(r * Math.tan(half)) * 180 / Math.PI;
        const k = deg / 2.5, i = Math.floor(k), t = k - i;
        const a = curve[i] === undefined ? 0 : curve[i];
        const b = curve[i + 1] === undefined ? 0 : curve[i + 1];
        const v = r > 1 ? 0 : Math.round(255 * Math.max(0, a + (b - a) * t));
        const o = (y * N + x) * 4;
        img.data[o] = img.data[o + 1] = img.data[o + 2] = v;
        img.data[o + 3] = 255;
      }
    }
    g.putImageData(img, 0, 0);
    const tex = new THREE.CanvasTexture(c);
    tex.colorSpace = THREE.NoColorSpace;
    iesCache.set(key, tex);
    return tex;
  }

  function lightColor(l, fallback) {
    return l.rgb != null ? new THREE.Color(l.rgb) : cctColor(l.cct || fallback);
  }

  function quad(pos, a, b, c, d) { pos.push(a.x, a.y, a.z, b.x, b.y, b.z, c.x, c.y, c.z, a.x, a.y, a.z, c.x, c.y, c.z, d.x, d.y, d.z); }

  function meshFrom(pos, mat, id) {
    const g = new THREE.BufferGeometry();
    g.setAttribute('position', new THREE.Float32BufferAttribute(pos, 3));
    g.computeVertexNormals();
    const m = new THREE.Mesh(g, mat);
    if (id) m.name = id;
    if (id) { m.userData.id = id; picks.push(m); }
    return m;
  }

  // «Textura desde la foto» (ST.2): la foto enderezada de la localización,
  // de borde a borde de la cara de una pared o del contorno de un suelo.
  // Llega como las miniaturas (iris.thumbs) y va al glTF de Unreal.
  const photoMats = new Map();
  function photoMaterial(key) {
    const tx = key && thumbTex[key];
    if (!tx) return null;
    let m = photoMats.get(key);
    if (!m || m.map !== tx) {
      m = new THREE.MeshStandardMaterial({ map: tx, roughness: 0.88, side: THREE.DoubleSide });
      m.name = 'IRIS_foto_' + key.replace(/\.jpg$/, '');
      photoMats.set(key, m);
    }
    return m;
  }

  // A lo largo de la pared (0 al principio, 1 al final) y de su pie a lo
  // más alto.
  function photoWallUV(geo, w) {
    const pts = w.points, z0 = w.z0 || 0, top = Math.max(...w.tops, 0.1);
    const cum = [0];
    for (let k = 1; k < pts.length; k++) cum.push(cum[k - 1] + Math.hypot(pts[k][0] - pts[k - 1][0], pts[k][1] - pts[k - 1][1]));
    const total = Math.max(cum[cum.length - 1], 1e-3);
    const p = geo.attributes.position, uv = new Float32Array(p.count * 2);
    for (let i = 0; i < p.count; i++) {
      const x = p.getX(i), y = -p.getZ(i);
      let best = Infinity, s = 0;
      for (let k = 1; k < pts.length; k++) {
        const ax = pts[k - 1][0], ay = pts[k - 1][1], dx = pts[k][0] - ax, dy = pts[k][1] - ay;
        const len2 = dx * dx + dy * dy;
        if (len2 < 1e-9) continue;
        const t = clamp(((x - ax) * dx + (y - ay) * dy) / len2, 0, 1);
        const d = Math.hypot(ax + dx * t - x, ay + dy * t - y);
        if (d < best) { best = d; s = cum[k - 1] + t * (cum[k] - cum[k - 1]); }
      }
      uv[i * 2] = s / total;
      uv[i * 2 + 1] = (p.getY(i) - z0) / top;
    }
    geo.setAttribute('uv', new THREE.BufferAttribute(uv, 2));
  }

  // Sobre el contorno de un forjado, visto desde arriba (antes del giro).
  function photoSolidUV(geo) {
    geo.computeBoundingBox();
    const b = geo.boundingBox, w = Math.max(b.max.x - b.min.x, 1e-3), h = Math.max(b.max.y - b.min.y, 1e-3);
    const p = geo.attributes.position, uv = new Float32Array(p.count * 2);
    for (let i = 0; i < p.count; i++) {
      uv[i * 2] = (p.getX(i) - b.min.x) / w;
      uv[i * 2 + 1] = (p.getY(i) - b.min.y) / h;
    }
    geo.setAttribute('uv', new THREE.BufferAttribute(uv, 2));
  }

  function insidePoly(x, y, poly) {
    let inside = false;
    for (let i = 0, j = poly.length - 1; i < poly.length; j = i++) {
      const a = poly[i], b = poly[j];
      if ((a[1] > y) !== (b[1] > y) && x < (b[0] - a[0]) * (y - a[1]) / (b[1] - a[1]) + a[0]) inside = !inside;
    }
    return inside;
  }

  const stripes = (() => {
    const c = document.createElement('canvas');
    c.width = 64; c.height = 4;
    const x = c.getContext('2d');
    x.fillStyle = '#f3efe8'; x.fillRect(0, 0, 64, 4);
    x.fillStyle = '#c3333a'; x.fillRect(0, 0, 32, 4);
    return c;
  })();

  function addHall(h) {
    const g = h.roofGrid, z0 = h.z0 || 0;
    const pos = [], uv = [];
    const P = (i, j) => [g.origin[0] + g.stepX * i, g.origin[1] + g.stepY * j, z0 + g.z[j * (g.nx + 1) + i]];
    for (let j = 0; j < g.ny; j++) {
      for (let i = 0; i < g.nx; i++) {
        const a = P(i, j), b = P(i + 1, j), c = P(i + 1, j + 1), d = P(i, j + 1);
        const cx = (a[0] + c[0]) / 2, cy = (a[1] + c[1]) / 2;
        if (!insidePoly(cx, cy, h.outline)) continue;
        for (const p of [a, b, c, a, c, d]) {
          const v = V(p[0], p[1], p[2]);
          pos.push(v.x, v.y, v.z);
          uv.push(p[0], p[1] / 10);
        }
      }
    }
    const geo = new THREE.BufferGeometry();
    geo.setAttribute('position', new THREE.Float32BufferAttribute(pos, 3));
    geo.setAttribute('uv', new THREE.Float32BufferAttribute(uv, 2));
    geo.computeVertexNormals();
    let mat;
    if (h.roof === 'tensile') {
      const tx = new THREE.CanvasTexture(stripes);
      tx.wrapS = tx.wrapT = THREE.RepeatWrapping;
      tx.colorSpace = THREE.SRGBColorSpace;
      mat = new THREE.MeshStandardMaterial({ map: tx, roughness: 0.8, side: THREE.DoubleSide, transparent: true, opacity: 0.9 });
    } else if (h.roofMat && matDefs[h.roofMat]) {
      // La cubierta de la biblioteca (AM.1): translúcida, para ver dentro.
      mat = archMaterial(h.roofMat, true);
    } else {
      mat = new THREE.MeshStandardMaterial({ color: 0x9aa3ab, metalness: 0.3, roughness: 0.6, side: THREE.DoubleSide, transparent: true, opacity: 0.6, depthWrite: false });
    }
    let roofGeo = geo;
    if (mat.map) roofGeo = boxUV(geo, mat) || geo;
    const roof = new THREE.Mesh(roofGeo, mat);
    if (!clearView && h.roof !== 'tensile') {
      let solid = h.roofMat && matDefs[h.roofMat] ? archMaterial(h.roofMat, false) : null;
      if (!solid) { solid = mat.clone(); solid.transparent = false; solid.opacity = 1; solid.depthWrite = true; solidOf.set(solid, mat); }
      twoLooks(roof, solid, mat);
    }
    tagPiece(roof, { uid: h.id + ':cubierta', cls: h.cls, mat: h.roofMat });
    roof.visible = showRoof;
    roofs.push(roof);
    root.add(roof);
    // Suelo de la nave, a su cota.
    const shape = new THREE.Shape(h.outline.map((p) => new THREE.Vector2(p[0], p[1])));
    const floorArch = h.floorMat && archMaterial(h.floorMat, false);
    let floorGeo = new THREE.ShapeGeometry(shape);
    if (floorArch) floorGeo = boxUV(floorGeo, floorArch) || floorGeo;
    const floor = new THREE.Mesh(floorGeo, floorArch || new THREE.MeshStandardMaterial({ color: 0xb9a98e, roughness: 0.9 }));
    tagPiece(floor, { uid: h.id + ':suelo', cls: h.cls, mat: h.floorMat });
    floor.rotation.x = -Math.PI / 2;
    floor.position.y = z0 + 0.005;
    root.add(floor);
  }

  const wallMat = new THREE.MeshStandardMaterial({ color: 0xc3c9ce, roughness: 0.85, side: THREE.DoubleSide, transparent: true, opacity: 0.6, depthWrite: false });
  const wallSolid = new THREE.MeshStandardMaterial({ color: 0xd9dcdf, roughness: 0.9, side: THREE.DoubleSide });
  // Paredes con material elegido en la planta: su color, tanto aquí como en
  // el glTF que va a Unreal. Allí van siempre opacas (solidOf).
  const surfaceMats = new Map();
  const solidOf = new WeakMap();
  // Una pared sin material es de yeso, con lo que devuelve la pared blanca del
  // fotómetro (75 %). A Unreal va con el color neutro de siempre.
  const RAW_WALL = '_wall';
  const rawWallDef = { rgb: 0xbfbfbf, rough: 0.95, tex: { file: 'Plaster001', w: 3, h: 3, tint: [1.142, 1.142, 1.142] } };
  function wallMaterial(w, solid) {
    if (w.mat && matDefs[w.mat]) return archMaterial(w.mat, !clearView && !solid);
    if (w.rgb == null) return clearView ? wallSolid : archMaterial(RAW_WALL, !solid);
    let m = surfaceMats.get(w.rgb);
    if (!m) {
      const solid = wallSolid.clone();
      solid.color.setHex(w.rgb);
      const seen = wallMat.clone();
      seen.color.setHex(w.rgb);
      solidOf.set(seen, solid);
      m = { solid, seen };
      surfaceMats.set(w.rgb, m);
    }
    return clearView || solid ? m.solid : m.seen;
  }
  // Una pared translúcida con grosor enseña solo la cara que mira a la cámara:
  // la de atrás está a la sombra de esa y se vería por encima, apagándola.
  // `slab` hace las caras hacia dentro, así que esas son las de «detrás»; y
  // three.js toma entonces la sombra de la otra cara, sin manchas en la que
  // se ve. Al glTF va el material de siempre.
  const oneSided = new WeakMap(), bothSides = new WeakMap();
  function nearFaceOnly(m, solid) {
    if (!m || (!m.transparent && !solid) || m.side !== THREE.DoubleSide || m.transmission > 0) return m;
    let one = oneSided.get(m);
    if (!one) {
      one = m.defines && 'IRIS_WEAR' in m.defines ? worn(m.clone()) : m.clone();
      one.side = THREE.BackSide;
      // Lo que tapaban las dos caras juntas.
      one.opacity = m.transparent ? 1 - (1 - m.opacity) ** 2 : 1;
      solidOf.set(one, solidOf.get(m) || m);
      oneSided.set(m, one);
      bothSides.set(one, m);
    }
    return one;
  }
  const edgeMat = new THREE.LineBasicMaterial({ color: 0x3c4249 });
  // Desde dentro del set y por la cámara, paredes y cubiertas son opacas;
  // desde fuera son translúcidas, para ver lo que hay dentro (N.4).
  let looks = [], opaqueWalls = false;
  const wallsBox = new THREE.Box3();
  function twoLooks(mesh, solid, seen) {
    mesh.userData.looks = { solid, seen };
    mesh.material = opaqueWalls ? solid : seen;
    looks.push(mesh);
  }
  function setOpaque(on) {
    if (on === opaqueWalls) return;
    opaqueWalls = on;
    for (const m of looks) m.material = on ? m.userData.looks.solid : m.userData.looks.seen;
  }
  const insideSet = () => !!camView || (cam === camP && wallsBox.containsPoint(cam.position));

  // Biblioteca de materiales (plan AM.1): IRIS manda en `materials` los que
  // usa la escena, con su PBR y su textura CC0 (en textures/, a la escala
  // real que dice cada una). Cada uno se construye una vez; «seen» es la
  // versión translúcida de las paredes fuera de «Maqueta».
  let matDefs = {};
  const archMats = new Map();
  const texCache = new Map();
  function texture(file, kind, srgb) {
    const key = file + '_' + kind;
    let t = texCache.get(key);
    if (!t) {
      t = new THREE.TextureLoader().load('textures/' + key + '.jpg');
      t.wrapS = t.wrapT = THREE.RepeatWrapping;
      t.anisotropy = 4;
      if (srgb) t.colorSpace = THREE.SRGBColorSpace;
      texCache.set(key, t);
    }
    return t;
  }
  function archMaterial(id, seen) {
    const d = matDefs[id];
    if (!d) return null;
    let m = archMats.get(id);
    if (!m) {
      // Sin mapa de entorno un metal se ve negro: aquí se rebaja; al glTF de
      // Unreal va el de verdad (forExport).
      const opts = { roughness: d.rough != null ? d.rough : 0.85, metalness: Math.min(d.metal || 0, 0.35), side: THREE.DoubleSide };
      if (d.tex) {
        opts.map = texture(d.tex.file, 'albedo', true);
        opts.normalMap = texture(d.tex.file, 'normal', false);
        opts.roughnessMap = texture(d.tex.file, 'rough', false);
        if (d.tex.metalMap) opts.metalnessMap = texture(d.tex.file, 'metal', false);
        const t = d.tex.tint || [1, 1, 1];
        opts.color = new THREE.Color(t[0], t[1], t[2]);
      } else {
        opts.color = new THREE.Color().setHex(d.rgb, THREE.LinearSRGBColorSpace);
      }
      let solid;
      if (d.trans > 0) {
        solid = new THREE.MeshPhysicalMaterial(Object.assign(opts, { transmission: d.trans, ior: d.ior || 1.5, transparent: true, opacity: 1 - d.trans * 0.6, depthWrite: false }));
      } else {
        solid = worn(new THREE.MeshStandardMaterial(opts));
        if (id === RAW_WALL) solid.normalScale.set(0.35, 0.35);
      }
      solid.name = 'IRIS_' + id;
      solid.userData.irisMat = id;
      solid.userData.metal = d.metal || 0;
      const see = solid.transmission > 0 ? solid.clone() : worn(solid.clone());
      see.transparent = true;
      see.opacity = Math.min(see.opacity, 0.6);
      see.depthWrite = false;
      solidOf.set(see, solid);
      if (id === RAW_WALL) { solidOf.set(solid, wallSolid); solidOf.set(see, wallSolid); }
      m = { solid, seen: see, def: JSON.stringify(d) };
      archMats.set(id, m);
    }
    return seen ? m.seen : m.solid;
  }
  // Coordenadas de textura en metros (proyección por caras, como una caja):
  // cada cara toma los dos ejes que no son su normal, así una pared, un
  // suelo o una extrusión repiten la textura a su tamaño real.
  function boxUV(geo, mat) {
    if (!mat || !mat.map) return;
    const d = matDefs[mat.userData.irisMat] || {};
    const tw = (d.tex && d.tex.w) || 1, th = (d.tex && d.tex.h) || 1;
    const g = geo.index ? geo.toNonIndexed() : geo;
    const p = g.attributes.position, n = g.attributes.normal;
    if (!n) g.computeVertexNormals();
    const nn = g.attributes.normal;
    const uv = new Float32Array(p.count * 2);
    for (let i = 0; i < p.count; i += 3) {
      // La normal de la cara manda en los tres vértices: sin costuras raras.
      let ax = 0, ay = 0, az = 0;
      for (let k = 0; k < 3 && i + k < p.count; k++) { ax += nn.getX(i + k); ay += nn.getY(i + k); az += nn.getZ(i + k); }
      ax = Math.abs(ax); ay = Math.abs(ay); az = Math.abs(az);
      for (let k = 0; k < 3 && i + k < p.count; k++) {
        const x = p.getX(i + k), y = p.getY(i + k), z = p.getZ(i + k);
        let u, v;
        if (ay >= ax && ay >= az) { u = x; v = z; } else if (ax >= az) { u = z; v = y; } else { u = x; v = y; }
        uv[(i + k) * 2] = u / tw;
        uv[(i + k) * 2 + 1] = v / th;
      }
    }
    g.setAttribute('uv', new THREE.BufferAttribute(uv, 2));
    return g;
  }
  // Nombre y datos de una pieza para Unreal (AM.U1): IRIS_<clase>_<uid>, y
  // su uid, clase y material en los `extras` del glTF.
  function tagPiece(mesh, item) {
    const uid = item.uid || item.id;
    if (!uid) return;
    mesh.name = 'IRIS_' + (item.cls || 'architecture') + '_' + String(uid).replace(/[^A-Za-z0-9_-]/g, '_');
    mesh.userData.iris = { uid: String(uid), cls: item.cls || 'architecture', mat: item.mat || null, name: item.name || null };
    // En Unreal la hace un asset (AM.U2): no va en la estructura.
    if (item.linked) mesh.userData.iris.linked = true;
  }
  const glassMat = new THREE.MeshStandardMaterial({ color: 0x9fc7d6, roughness: 0.1, metalness: 0.1, side: THREE.DoubleSide, transparent: true, opacity: 0.25, depthWrite: false });

  // Un tramo de pared con grosor (CA.1): las dos caras, el canto de arriba,
  // el de abajo y los dos de los lados.
  // `ea` y `eb` (AM.4): lo que se alarga cada cara [+, −] en el extremo a
  // y en el b para unirse a la pared vecina. `outB`: la cara + (la B de la
  // planta) va aparte si es de otro material.
  function slab(out, a, b, z0, zLoA, zLoB, zHiA, zHiB, t, ea, eb, outB) {
    const dx = b[0] - a[0], dy = b[1] - a[1], len = Math.hypot(dx, dy) || 1;
    const ux = dx / len, uy = dy / len;
    const nx = -dy / len * t / 2, ny = dx / len * t / 2;
    const P = (p, s, z, e) => V(p[0] + nx * s + ux * e, p[1] + ny * s + uy * e, z0 + z);
    const eap = ea ? -ea[0] : 0, eam = ea ? -ea[1] : 0, ebp = eb ? eb[0] : 0, ebm = eb ? eb[1] : 0;
    const a0 = P(a, 1, zLoA, eap), b0 = P(b, 1, zLoB, ebp), b1 = P(b, 1, zHiB, ebp), a1 = P(a, 1, zHiA, eap);
    const c0 = P(a, -1, zLoA, eam), d0 = P(b, -1, zLoB, ebm), d1 = P(b, -1, zHiB, ebm), c1 = P(a, -1, zHiA, eam);
    quad(outB || out, a0, b0, b1, a1);
    quad(out, d0, c0, c1, d1);
    quad(out, a1, b1, d1, c1);
    quad(out, c0, d0, b0, a0);
    quad(out, c0, a0, a1, c1);
    quad(out, b0, d0, d1, b1);
  }

  // Una tabla de p a q (en planta), de z0 a z1 y de grosor t.
  function plank(p, q, z0, z1, t, mat) {
    const dx = q[0] - p[0], dy = q[1] - p[1], len = Math.hypot(dx, dy);
    if (len < 0.01 || z1 - z0 < 0.01) return null;
    const m = new THREE.Mesh(new THREE.BoxGeometry(len, z1 - z0, t), mat);
    m.position.copy(V((p[0] + q[0]) / 2, (p[1] + q[1]) / 2, (z0 + z1) / 2));
    m.rotation.y = Math.atan2(dy, dx);
    return m;
  }

  const leafMat = new THREE.MeshStandardMaterial({ color: 0x8a6a4a, roughness: 0.7 });
  const frameMat = new THREE.MeshStandardMaterial({ color: 0x6e6a64, roughness: 0.6 });

  // Puertas y ventanas con su marco y sus hojas (CA.2). Una puerta cerrada
  // tapa el hueco; abierta, la hoja gira sobre la bisagra.
  // El cuerpo de cada aparato según su forma (CA.3). Mira hacia [aim]
  // salvo el tubo, que va a lo largo de su eje.
  function fixtureBody(f, col, aim) {
    const body = new THREE.Group();
    const glow = new THREE.MeshBasicMaterial({ color: f.on ? col : 0x333333 });
    if (f.shape === 'tube') {
      const len = f.lengthM || 1.2;
      const tube = new THREE.Mesh(new THREE.CylinderGeometry(0.022, 0.022, len, 12), glow);
      const ax = f.axis || [0, 0, 1];
      const dir = V(ax[0], ax[1], ax[2]).normalize();
      const q = new THREE.Quaternion().setFromUnitVectors(new THREE.Vector3(0, 1, 0), dir);
      tube.quaternion.copy(q);
      body.add(tube);
      // Los dos tapones de los extremos.
      for (const s of [-1, 1]) {
        const cap = new THREE.Mesh(new THREE.CylinderGeometry(0.028, 0.028, 0.05, 10), dark);
        cap.quaternion.copy(q);
        cap.position.copy(dir.clone().multiplyScalar(s * (len / 2 + 0.02)));
        body.add(cap);
      }
      return body;
    }
    if (f.shape === 'lamp') {
      // Farol de cristal con su sombrerete (CA.5).
      const glass = new THREE.Mesh(new THREE.CylinderGeometry(0.16, 0.11, 0.38, 6), glow);
      const hat = new THREE.Mesh(new THREE.ConeGeometry(0.22, 0.16, 6), dark);
      hat.position.y = 0.27;
      const base = new THREE.Mesh(new THREE.CylinderGeometry(0.06, 0.04, 0.08, 6), dark);
      base.position.y = -0.23;
      body.add(glass, hat, base);
      const back = f.back || [0, 1];
      const bx = back[0], bz = -back[1];
      if (f.lampStyle === 'pole') {
        const h = Math.max(0.5, f.pos[2] - (f.ground || 0) - 0.27);
        const pole = new THREE.Mesh(new THREE.CylinderGeometry(0.05, 0.07, h, 10), dark);
        pole.position.y = -0.27 - h / 2;
        body.add(pole);
      } else {
        // Brazo de 60 cm hasta la fachada, con su codo.
        const arm = new THREE.Mesh(new THREE.CylinderGeometry(0.02, 0.02, 0.6, 8), dark);
        arm.rotation.z = Math.PI / 2;
        const holder = new THREE.Group();
        holder.add(arm);
        holder.rotation.y = Math.atan2(-bz, bx);
        holder.position.set(bx * 0.3, 0.33, bz * 0.3);
        const plate = new THREE.Mesh(new THREE.BoxGeometry(0.04, 0.3, 0.16), dark);
        plate.position.set(bx * 0.6, 0.3, bz * 0.6);
        plate.rotation.y = Math.atan2(-bz, bx);
        const hook = new THREE.Mesh(new THREE.CylinderGeometry(0.015, 0.015, 0.1, 6), dark);
        hook.position.y = 0.36;
        body.add(holder, plate, hook);
      }
      return body;
    }
    const inner = new THREE.Group();
    if (f.shape === 'panel') {
      const s = Math.max(0.3, Math.min((f.source && f.source.sizeM) || 0.6, 1.5));
      inner.add(new THREE.Mesh(new THREE.BoxGeometry(s, s * 0.6, 0.06), dark));
      const face = new THREE.Mesh(new THREE.PlaneGeometry(s * 0.92, s * 0.55), glow);
      face.position.z = 0.032;
      inner.add(face);
    } else if (f.shape === 'softbox') {
      const s = Math.max(0.5, Math.min((f.source && f.source.sizeM) || 0.9, 2));
      const box = new THREE.Mesh(new THREE.CylinderGeometry(s * 0.55, 0.12, s * 0.5, 4, 1, true), new THREE.MeshStandardMaterial({ color: 0x2a2a2a, side: THREE.DoubleSide }));
      box.rotation.x = -Math.PI / 2;
      box.rotation.y = Math.PI / 4;
      box.position.z = -s * 0.25;
      inner.add(box);
      const face = new THREE.Mesh(new THREE.PlaneGeometry(s * 0.76, s * 0.76), glow);
      inner.add(face);
    } else if (f.shape === 'practical') {
      const bulb = new THREE.Mesh(new THREE.SphereGeometry(0.07, 14, 10), glow);
      const cap = new THREE.Mesh(new THREE.CylinderGeometry(0.03, 0.03, 0.06, 10), dark);
      cap.position.y = 0.08;
      body.add(bulb, cap);
      return body;
    } else {
      const can = new THREE.Mesh(new THREE.CylinderGeometry(0.15, 0.17, 0.4, 14), dark);
      can.rotation.x = Math.PI / 2;
      inner.add(can);
      const lens = new THREE.Mesh(new THREE.CircleGeometry(0.13, 18), glow);
      lens.position.z = 0.205;
      inner.add(lens);
    }
    body.add(inner);
    // Se orienta hacia el punto al que apunta una vez colocado.
    body.userData.lookAt = !!aim;
    return body;
  }

  // Calzada y aceras de una calle (CA.6): la acera sube lo que el bordillo.
  const roadMat = new THREE.MeshStandardMaterial({ color: 0x34363b, roughness: 0.95, side: THREE.DoubleSide });
  const walkMat = new THREE.MeshStandardMaterial({ color: 0x8f887c, roughness: 0.9, side: THREE.DoubleSide });
  function addSurface(s) {
    const shape = new THREE.Shape(s.outline.map((p) => new THREE.Vector2(p[0], p[1])));
    const top = s.top || 0;
    const geo = top > 0.01
      ? new THREE.ExtrudeGeometry(shape, { depth: top, bevelEnabled: false })
      : new THREE.ShapeGeometry(shape);
    const arch = s.mat && archMaterial(s.mat, false);
    const m = new THREE.Mesh(geo, arch || (s.kind === 'road' ? roadMat : walkMat));
    m.rotation.x = -Math.PI / 2;
    if (arch) {
      // En metros del suelo: la proyección sale antes del giro.
      const g = boxUV(geo, arch);
      if (g && g !== geo) m.geometry = g;
    }
    tagPiece(m, s);
    m.position.y = (s.z0 || 0) + (top > 0.01 ? 0 : 0.006);
    m.receiveShadow = true;
    L.walls.add(m);
  }

  // Forjado o volumen (AM.2): su contorno estirado de z0 a z1, con el
  // material de la biblioteca en todas sus caras.
  const solidFallback = new THREE.MeshStandardMaterial({ color: 0xcfcac2, roughness: 0.85, side: THREE.DoubleSide });
  function addSolid(s) {
    if (!s.outline || s.outline.length < 3) return;
    // Con cubierta (AM.3), las paredes llegan al alero y encima va ella.
    const h = (s.eave != null ? s.eave : (s.z1 || 0)) - (s.z0 || 0);
    if (h < 0.005) return;
    const shape = new THREE.Shape(s.outline.map((p) => new THREE.Vector2(p[0], p[1])));
    // Sus huecos (AM.2): el de una escalera, un patio.
    for (const hole of s.holes || []) {
      if (hole.length >= 3) shape.holes.push(new THREE.Path(hole.map((p) => new THREE.Vector2(p[0], p[1]))));
    }
    let geo = new THREE.ExtrudeGeometry(shape, { depth: h, bevelEnabled: false });
    const photo = photoMaterial(s.photo);
    const mat = photo || (s.mat && archMaterial(s.mat, false)) || solidFallback;
    if (photo) photoSolidUV(geo);
    else if (mat.map) geo = boxUV(geo, mat) || geo;
    const m = new THREE.Mesh(geo, mat);
    m.rotation.x = -Math.PI / 2;
    m.position.y = s.z0 || 0;
    m.castShadow = m.receiveShadow = true;
    m.userData.id = s.id;
    // Se mueve en planta y se empuja o se tira de su altura (AM.2).
    m.userData.movable = true; m.userData.dragY = s.z0 || 0; m.userData.liftable = true;
    picks.push(m);
    tagPiece(m, s);
    L.walls.add(m);
    if (clearView) {
      const edges = new THREE.LineSegments(new THREE.EdgesGeometry(geo, 30), edgeMat);
      edges.rotation.x = -Math.PI / 2;
      edges.position.y = s.z0 || 0;
      edges.userData.edges = true;
      L.walls.add(edges);
    }
    // La cubierta y los hastiales, en triángulos que ya manda IRIS.
    const tris = (flat, material, tag) => {
      if (!flat || flat.length < 9) return;
      const pos = [];
      for (let i = 0; i + 2 < flat.length; i += 3) {
        const v = V(flat[i], flat[i + 1], flat[i + 2]);
        pos.push(v.x, v.y, v.z);
      }
      const piece = meshFrom(pos, material, null);
      if (material.map) boxUV(piece.geometry, material);
      piece.castShadow = piece.receiveShadow = true;
      piece.userData.id = s.id;
      picks.push(piece);
      tagPiece(piece, { uid: s.id + ':' + tag, cls: s.cls, mat: tag === 'cubierta' ? s.roofMat : s.mat, name: s.name, linked: s.linked });
      L.walls.add(piece);
    };
    tris(s.gableTris, mat, 'hastiales');
    tris(s.roofTris, (s.roofMat && archMaterial(s.roofMat, false)) || mat, 'cubierta');
  }

  // Escalera o rampa (AM.6): los peldaños en triángulos que ya manda IRIS.
  function addStair(s) {
    if (!s.tris || s.tris.length < 9) return;
    const pos = [];
    for (let i = 0; i + 2 < s.tris.length; i += 3) {
      const v = V(s.tris[i], s.tris[i + 1], s.tris[i + 2]);
      pos.push(v.x, v.y, v.z);
    }
    const mat = (s.mat && archMaterial(s.mat, false)) || solidFallback;
    const m = meshFrom(pos, mat, s.id);
    if (mat.map) boxUV(m.geometry, mat);
    m.castShadow = m.receiveShadow = true;
    tagPiece(m, s);
    L.walls.add(m);
    if (clearView) {
      const edges = new THREE.LineSegments(new THREE.EdgesGeometry(m.geometry, 30), edgeMat);
      edges.userData.edges = true;
      L.walls.add(edges);
    }
  }

  // Terreno (AM.7): triángulos y normales ya hechos por IRIS, lisos; el
  // agua, un plano que no echa sombra.
  function addTerrain(t) {
    if (!t.tris || t.tris.length < 9) return;
    const pos = [], nor = [];
    for (let i = 0; i + 2 < t.tris.length; i += 3) {
      const v = V(t.tris[i], t.tris[i + 1], t.tris[i + 2]);
      pos.push(v.x, v.y, v.z);
      const n = t.norms && t.norms.length > i + 2 ? V(t.norms[i], t.norms[i + 1], t.norms[i + 2]) : new THREE.Vector3(0, 1, 0);
      nor.push(n.x, n.y, n.z);
    }
    const g = new THREE.BufferGeometry();
    g.setAttribute('position', new THREE.Float32BufferAttribute(pos, 3));
    g.setAttribute('normal', new THREE.Float32BufferAttribute(nor, 3));
    const mat = (t.mat && archMaterial(t.mat, false)) || solidFallback;
    if (mat.map) {
      // Vista desde arriba: la textura a su tamaño real.
      const d = matDefs[t.mat] || {};
      const tw = (d.tex && d.tex.w) || 1, th = (d.tex && d.tex.h) || 1;
      const uv = new Float32Array(pos.length / 3 * 2);
      for (let k = 0; k < pos.length / 3; k++) { uv[k * 2] = pos[k * 3] / tw; uv[k * 2 + 1] = pos[k * 3 + 2] / th; }
      g.setAttribute('uv', new THREE.BufferAttribute(uv, 2));
    }
    const m = new THREE.Mesh(g, mat);
    m.name = t.id;
    m.userData.id = t.id;
    picks.push(m);
    m.castShadow = !t.water;
    m.userData.water = !!t.water;
    m.receiveShadow = true;
    if (!t.water) { m.userData.terrain = true; terrainMeshes.push(m); }
    tagPiece(m, t);
    L.walls.add(m);
  }

  function addLeaves(o, z0, top) {
    if (!o.span) return;
    const a = [o.span[0], o.span[1]], b = [o.span[2], o.span[3]];
    // En un arco, el marco y las hojas llegan a los arranques (AM.4).
    const lo = z0 + (o.sill || 0), hi = z0 + Math.min((o.head || 2.1) - (o.rise || 0), top || 99);
    const dx = b[0] - a[0], dy = b[1] - a[1], len = Math.hypot(dx, dy) || 1;
    const ux = dx / len * 0.03, uy = dy / len * 0.03;
    const parts = [
      plank([a[0] - ux, a[1] - uy], [a[0] + ux, a[1] + uy], lo, hi, 0.14, frameMat),
      plank([b[0] - ux, b[1] - uy], [b[0] + ux, b[1] + uy], lo, hi, 0.14, frameMat),
      plank(a, b, hi, hi + 0.05, 0.14, frameMat),
    ];
    if (o.kind === 'window') parts.push(plank(a, b, lo - 0.04, lo, 0.18, frameMat));
    for (const l of o.leaves || []) parts.push(plank([l[0], l[1]], [l[2], l[3]], lo + 0.01, hi - 0.01, 0.04, leafMat));
    for (const m of parts) {
      if (!m) continue;
      // La puerta o la ventana la hace en Unreal un asset (AM.U2).
      if (o.linked) m.userData.iris = { linked: true };
      L.walls.add(m);
    }
  }

  function addWall(w) {
    const pts = w.points, z0 = w.z0 || 0, holes = w.openings || [];
    // Con su grosor (AM.4: también fuera de «Maqueta», así llega a Unreal).
    const thick = w.thick || 0;
    const cum = [0];
    for (let k = 1; k < pts.length; k++) cum.push(cum[k - 1] + Math.hypot(pts[k][0] - pts[k - 1][0], pts[k][1] - pts[k - 1][1]));
    const pos = [], glass = [];
    // La cara B de otro material (AM.4) va en su propio grupo.
    const posB = w.matB && matDefs[w.matB] ? [] : null;
    // Esquinas unidas (AM.4): [inicio izq., inicio der., final izq., final
    // der.] de la planta; la cara + de aquí es la derecha de la planta.
    const ext = w.ext || null;
    const total = cum[cum.length - 1];
    // Arco (AM.4): el alto de la parte de arriba del hueco en s.
    const headAt = (o, s) => {
      if (!o.arch || !(o.rise > 0)) return o.head;
      const half = (o.to - o.from) / 2, x = s - (o.from + half), spring = o.head - o.rise;
      if (half <= 0) return o.head;
      if (o.arch === 'round') return spring + o.rise * Math.sqrt(Math.max(0, 1 - (x / half) * (x / half)));
      const r = (half * half + o.rise * o.rise) / (2 * o.rise);
      return spring + o.rise - (r - Math.sqrt(Math.max(0, r * r - x * x)));
    };
    for (let k = 1; k < pts.length; k++) {
      const s0 = cum[k - 1], s1 = cum[k];
      if (s1 - s0 < 1e-6) continue;
      const cuts = [s0, s1];
      for (const o of holes) {
        for (const s of [o.from, o.to]) if (s > s0 && s < s1) cuts.push(s);
        // El arco, en tramos cortos.
        if (o.arch && o.rise > 0) for (let i = 1; i < 16; i++) { const s = o.from + (o.to - o.from) * i / 16; if (s > s0 && s < s1) cuts.push(s); }
      }
      cuts.sort((a, b) => a - b);
      const at = (s) => { const t = (s - s0) / (s1 - s0); return [lerp(pts[k - 1][0], pts[k][0], t), lerp(pts[k - 1][1], pts[k][1], t), lerp(w.tops[k - 1], w.tops[k], t)]; };
      for (let c = 1; c < cuts.length; c++) {
        const a = at(cuts[c - 1]), b = at(cuts[c]);
        if (cuts[c] - cuts[c - 1] < 1e-6) continue;
        const mid = (cuts[c - 1] + cuts[c]) / 2;
        const hole = holes.find((o) => mid > o.from && mid < o.to);
        const ea = ext && cuts[c - 1] < 1e-6 ? [ext[1], ext[0]] : null;
        const eb = ext && cuts[c] > total - 1e-6 ? [ext[3], ext[2]] : null;
        const face = (zLoA, zLoB, zHiA, zHiB, out) => {
          if (zHiA - zLoA < 1e-3 && zHiB - zLoB < 1e-3) return;
          if (thick > 0 && out === pos) return slab(out, a, b, z0, zLoA, zLoB, zHiA, zHiB, thick, ea, eb, posB);
          quad(out, V(a[0], a[1], z0 + zLoA), V(b[0], b[1], z0 + zLoB), V(b[0], b[1], z0 + zHiB), V(a[0], a[1], z0 + zHiA));
        };
        if (!hole) {
          face(0, 0, a[2], b[2], pos);
        } else {
          const ha = headAt(hole, cuts[c - 1]), hb = headAt(hole, cuts[c]);
          face(0, 0, hole.sill, hole.sill, pos);
          face(Math.min(ha, a[2]), Math.min(hb, b[2]), a[2], b[2], pos);
          if (hole.glass) face(hole.sill, hole.sill, Math.min(ha, a[2]), Math.min(hb, b[2]), glass);
        }
      }
    }
    let wall;
    const two = !!(posB && posB.length);
    const mats = (solid) => (two ? [wallMaterial(w, solid), archMaterial(w.matB, !clearView && !solid)] : wallMaterial(w, solid));
    const solidMats = mats(true);
    if (two) {
      // Dos materiales en una sola pieza: un grupo por cara.
      wall = meshFrom(pos.concat(posB), solidMats, w.id);
      wall.geometry.addGroup(0, pos.length / 3, 0);
      wall.geometry.addGroup(pos.length / 3, posB.length / 3, 1);
      const tex = solidMats.find((m) => m && m.map);
      if (tex) boxUV(wall.geometry, tex);
    } else {
      wall = meshFrom(pos, solidMats, w.id);
      if (solidMats && solidMats.map) boxUV(wall.geometry, solidMats);
    }
    const near = (m, solid) => (thick > 0 ? (Array.isArray(m) ? m.map((x) => nearFaceOnly(x, solid)) : nearFaceOnly(m, solid)) : m);
    const photo = photoMaterial(w.photo);
    if (photo) {
      wall.material = near(photo);
      photoWallUV(wall.geometry, w);
    } else if (!clearView) twoLooks(wall, near(solidMats, true), near(mats(false)));
    tagPiece(wall, w);
    L.walls.add(wall);
    // En «Maqueta», las aristas marcadas: esquinas y huecos se leen aunque
    // dos caras queden del mismo tono.
    if (clearView) {
      const edges = new THREE.LineSegments(new THREE.EdgesGeometry(wall.geometry, 30), edgeMat);
      edges.userData.edges = true;
      L.walls.add(edges);
    }
    for (const o of holes) addLeaves(o, z0, w.tops[0]);
    if (glass.length) L.glass.add(meshFrom(glass, glassMat, null));
  }

  // El techo que el fotómetro da por puesto en una sala cerrada: para el sol y
  // el cielo. Desde fuera no se ve, para no tapar la sala.
  const unseen = new THREE.MeshBasicMaterial({ transparent: true, opacity: 0, depthWrite: false, side: THREE.DoubleSide });
  function addCeiling(c) {
    if (!c.outline || c.outline.length < 3) return;
    const solid = archMaterial(RAW_WALL, false);
    const geo = new THREE.ShapeGeometry(new THREE.Shape(c.outline.map((p) => new THREE.Vector2(p[0], p[1]))));
    const m = new THREE.Mesh(boxUV(geo, solid) || geo, solid);
    m.rotation.x = -Math.PI / 2;
    // Un poco metido en la pared: a ras, el cielo se cuela por la junta.
    m.position.y = c.z - 0.012;
    m.raycast = () => {};
    twoLooks(m, solid, unseen);
    root.add(m);
    // El techo puede ir más alto que las paredes (un foco colgado a ras, o el
    // alto que se le puso a la sala): cada una sigue hasta él, o por el hueco
    // se vería el cielo.
    const turn = Math.sign(c.outline.reduce((s, p, i) => { const q = c.outline[(i + 1) % c.outline.length]; return s + p[0] * q[1] - q[0] * p[1]; }, 0));
    c.outline.forEach((start, i) => {
      const stop = c.outline[(i + 1) % c.outline.length], w = wallAlong(start, stop);
      if (!w || c.z - Math.min(w.a, w.b) < 0.005) return;
      // Dos centímetros hacia dentro y cuatro más larga: se cruza con el techo
      // y con la de al lado, sin rendijas en las juntas.
      const len = Math.hypot(stop[0] - start[0], stop[1] - start[1]) || 1, dx = (stop[0] - start[0]) / len, dy = (stop[1] - start[1]) / len;
      const shift = (o, k) => [o[0] - dy * turn * 0.02 + dx * k, o[1] + dx * turn * 0.02 + dy * k];
      const p = shift(start, -0.04), q = shift(stop, 0.04);
      const pos = [], mat = wallMaterial(w.wall, true);
      const from = (z) => Math.min(z, c.z) - 0.02;
      quad(pos, V(p[0], p[1], from(w.a)), V(q[0], q[1], from(w.b)), V(q[0], q[1], c.z), V(p[0], p[1], c.z));
      const up = meshFrom(pos, mat, null);
      if (mat.map) boxUV(up.geometry, mat);
      up.raycast = () => {};
      twoLooks(up, mat, unseen);
      root.add(up);
    });
  }
  // La pared que hay en el lado [p]-[q] de una sala, y su alto en cada punta.
  function wallAlong(p, q) {
    let best = null, near = 0.4;
    const mx = (p[0] + q[0]) / 2, my = (p[1] + q[1]) / 2;
    for (const w of lastScene.walls || []) {
      for (let k = 1; k < w.points.length; k++) {
        const a = w.points[k - 1], b = w.points[k], dx = b[0] - a[0], dy = b[1] - a[1], l2 = dx * dx + dy * dy;
        if (l2 < 1e-9) continue;
        const at = (x, y) => clamp(((x - a[0]) * dx + (y - a[1]) * dy) / l2, 0, 1);
        const m = at(mx, my), d = Math.hypot(a[0] + dx * m - mx, a[1] + dy * m - my);
        // Una que solo toca el lado de punta no es la suya.
        const turn = Math.abs(dx * (q[1] - p[1]) - dy * (q[0] - p[0])) / Math.sqrt(l2) / (Math.hypot(q[0] - p[0], q[1] - p[1]) || 1);
        if (d >= near || turn > 0.3) continue;
        near = d;
        const top = (s) => (w.z0 || 0) + lerp(w.tops[k - 1], w.tops[k], s);
        best = { wall: w, a: top(at(p[0], p[1])), b: top(at(q[0], q[1])) };
      }
    }
    return best;
  }

  function addDrape(d) {
    const s = d.samples, z0 = d.z0 || 0;
    if (!s || s.length < 2) return;
    const nv = 12, pos = [];
    const pleat = 0.32 - 0.12 * Math.min(d.fullness || 0, 1);
    const amp = 0.025 + 0.06 * Math.min(d.fullness || 0, 1);
    const cum = [0];
    for (let k = 1; k < s.length; k++) cum.push(cum[k - 1] + Math.hypot(s[k].p[0] - s[k - 1].p[0], s[k].p[1] - s[k - 1].p[1]));
    const sub = 6;
    const rows = [];
    for (let k = 0; k < s.length - 1; k++) {
      for (let q = 0; q < sub; q++) rows.push([k, q / sub]);
    }
    rows.push([s.length - 2, 1]);
    const col = rows.map(([k, f]) => {
      const a = s[k], b = s[k + 1];
      const dx = b.p[0] - a.p[0], dy = b.p[1] - a.p[1], len = Math.hypot(dx, dy) || 1;
      return { x: lerp(a.p[0], b.p[0], f), y: lerp(a.p[1], b.p[1], f), top: lerp(a.top, b.top, f), bottom: lerp(a.bottom, b.bottom, f), nx: -dy / len, ny: dx / len, s: lerp(cum[k], cum[k + 1], f) };
    });
    const vert = (c, v, end) => {
      const z = lerp(c.bottom, c.top, v);
      const o = amp * Math.sin(2 * Math.PI * c.s / pleat) * (0.55 + 0.45 * (1 - v)) * (end ? 0.3 : 1);
      return V(c.x + c.nx * o, c.y + c.ny * o, z0 + z);
    };
    for (let i = 0; i < col.length - 1; i++) {
      for (let j = 0; j < nv; j++) {
        const e0 = i === 0, e1 = i + 1 === col.length - 1;
        quad(pos, vert(col[i], j / nv, e0), vert(col[i + 1], j / nv, e1), vert(col[i + 1], (j + 1) / nv, e1), vert(col[i], (j + 1) / nv, e0));
      }
    }
    const clear = (d.transmission || 0) > 0.3;
    const def = (d.mat && matDefs[d.mat]) || {};
    const mat = new THREE.MeshStandardMaterial({ color: new THREE.Color(d.color || '#26262c'), roughness: def.rough != null ? def.rough : d.material === 'pvc' ? 0.15 : 0.92, side: THREE.DoubleSide, transparent: clear, opacity: clear ? 0.4 : 1 });
    const cloth = meshFrom(pos, mat, d.id);
    tagPiece(cloth, d);
    L.drapes.add(cloth);
    const rope = s.map((q) => V(q.p[0], q.p[1], z0 + q.top + 0.01));
    L.drapes.add(new THREE.Line(new THREE.BufferGeometry().setFromPoints(rope), new THREE.LineBasicMaterial({ color: 0x222222 })));
  }

  const steel = new THREE.MeshStandardMaterial({ color: 0xc8ccd0, metalness: 0.7, roughness: 0.35 });
  const lattice = new THREE.LineBasicMaterial({ color: 0x9aa2a9 });
  const dark = new THREE.MeshStandardMaterial({ color: 0x2a2d31, roughness: 0.6 });

  // La cámara de cine del 3D (UI.12), en metros, mirando hacia −Z.
  const camAccent = new THREE.MeshStandardMaterial({ color: 0xe8963f, roughness: 0.5, emissive: 0x3a2008 });
  const glassLens = new THREE.MeshStandardMaterial({ color: 0x1b2a3a, metalness: 0.4, roughness: 0.15 });
  function cameraBody() {
    const c = new THREE.Group();
    const box = (w, h, d, x, y, z, m) => {
      const b = new THREE.Mesh(new THREE.BoxGeometry(w, h, d), m || dark);
      b.position.set(x, y, z);
      c.add(b);
      return b;
    };
    const tube = (r, len, z, m, r2) => {
      const t = new THREE.Mesh(new THREE.CylinderGeometry(r2 === undefined ? r : r2, r, len, 20), m || dark);
      t.rotation.x = Math.PI / 2;
      t.position.set(0, 0, z);
      c.add(t);
      return t;
    };
    box(0.15, 0.17, 0.28, 0, 0.01, 0.1);            // cuerpo
    box(0.13, 0.15, 0.06, 0, 0.01, 0.27);           // batería
    tube(0.05, 0.17, -0.12);                        // objetivo
    tube(0.056, 0.025, -0.08, steel);               // anillo de foco
    tube(0.034, 0.003, -0.207, glassLens);          // lente
    box(0.19, 0.14, 0.012, 0, 0, -0.235);           // matte box: fondo
    box(0.19, 0.012, 0.09, 0, 0.07, -0.28);         // aletas
    box(0.19, 0.012, 0.09, 0, -0.07, -0.28);
    box(0.012, 0.14, 0.09, 0.095, 0, -0.28);
    box(0.012, 0.14, 0.09, -0.095, 0, -0.28);
    box(0.03, 0.03, 0.22, 0, 0.125, 0.08);          // asa
    box(0.05, 0.05, 0.11, -0.1, 0.07, 0.16);        // visor
    box(0.07, 0.05, 0.004, 0.08, 0.06, 0.05, glassLens).rotation.y = Math.PI / 2; // monitor
    box(0.02, 0.012, 0.02, 0.05, 0.1, -0.03, camAccent); // piloto
    box(0.155, 0.02, 0.2, 0, -0.08, 0.1, camAccent);     // franja de color
    return c;
  }
  // Un trípode vertical desde la cabeza hasta el suelo (altura h).
  function tripodOf(h) {
    const t = new THREE.Group();
    const head = new THREE.Mesh(new THREE.CylinderGeometry(0.06, 0.07, 0.07, 16), dark);
    head.position.y = -0.14;
    t.add(head);
    const top = new THREE.Vector3(0, -0.17, 0);
    const spread = Math.max(0.25, h * 0.32);
    for (let i = 0; i < 3; i++) {
      const a = (i / 3) * Math.PI * 2;
      const foot = new THREE.Vector3(Math.cos(a) * spread, -h, Math.sin(a) * spread);
      const d = foot.clone().sub(top);
      const leg = new THREE.Mesh(new THREE.CylinderGeometry(0.012, 0.016, d.length(), 8), steel);
      leg.position.copy(top.clone().add(d.clone().multiplyScalar(0.5)));
      leg.quaternion.setFromUnitVectors(new THREE.Vector3(0, 1, 0), d.normalize());
      t.add(leg);
    }
    return t;
  }
  // El encuadre de la cámara: cuatro aristas y el marco a 1,2 m.
  function viewConeOf(hfov, aspect) {
    const d = 1.2;
    const w = Math.tan(hfov / 2) * d;
    const h = w / Math.max(aspect, 0.1);
    const o = new THREE.Vector3(0, 0, -0.29);
    const c = [[-w, h], [w, h], [w, -h], [-w, -h]].map(([x, y]) => new THREE.Vector3(x, y, -0.29 - d));
    const pts = [];
    for (let i = 0; i < 4; i++) pts.push(o, c[i], c[i], c[(i + 1) % 4]);
    return new THREE.LineSegments(
      new THREE.BufferGeometry().setFromPoints(pts),
      new THREE.LineBasicMaterial({ color: 0xe8963f, transparent: true, opacity: 0.7 }),
    );
  }

  // Un truss de A a B (en planta) a la altura z0, o vertical (torre) desde A.
  function trussOf(A, B, z0, profile, s, vertical, id) {
    const offs = profile === 'triangle'
      ? [[-s / 2, 0], [s / 2, 0], [0, s * 0.87]]
      : profile === 'ladder' ? [[-s / 2, 0], [s / 2, 0]] : [[-s / 2, 0], [s / 2, 0], [-s / 2, s], [s / 2, s]];
    const faces = profile === 'triangle' ? [[0, 1], [0, 2], [1, 2]] : profile === 'ladder' ? [[0, 1]] : [[0, 1], [2, 3], [0, 2], [1, 3]];
    let P, L;
    if (vertical) {
      L = z0;
      P = (k, u) => V(A[0] + offs[k][0], A[1] + offs[k][1] - s / 2, u);
    } else {
      L = Math.hypot(B[0] - A[0], B[1] - A[1]);
      const ux = (B[0] - A[0]) / L, uy = (B[1] - A[1]) / L, nx = -uy, ny = ux;
      P = (k, u) => V(A[0] + ux * u + nx * offs[k][0], A[1] + uy * u + ny * offs[k][0], z0 + offs[k][1]);
    }
    const g = new THREE.Group();
    if (id) { g.userData.id = id; g.name = id; picks.push(g); }
    if (L < 0.05) return g;
    for (let k = 0; k < offs.length; k++) g.add(cyl(P(k, 0), P(k, L), 0.024, steel));
    const n = Math.max(1, Math.round(L / s)), pts = [];
    for (const [i, j] of faces) {
      for (let q = 0; q < n; q++) pts.push(P(q % 2 ? i : j, L * q / n), P(q % 2 ? j : i, L * (q + 1) / n));
      pts.push(P(i, 0), P(j, 0), P(i, L), P(j, L));
    }
    g.add(new THREE.LineSegments(new THREE.BufferGeometry().setFromPoints(pts), lattice));
    return g;
  }

  // ── Atrezzo ──────────────────────────────────────────────────────────
  // Formas sencillas por tipo, a sus medidas: lo justo para reconocerlo y
  // encuadrar. El modelo real (Fab, Megascans) solo vive en Unreal. Se
  // construyen mirando a −Z (el frente) con la base en el suelo.
  function catColor(cat) {
    return new THREE.Color(palette[cat] || '#9aa0a6');
  }

  function box(w, h, d, mat, x, y, z) {
    const m = new THREE.Mesh(new THREE.BoxGeometry(Math.max(w, 0.01), Math.max(h, 0.01), Math.max(d, 0.01)), mat);
    m.position.set(x || 0, y === undefined ? h / 2 : y, z || 0);
    return m;
  }

  function propShape(p, mat) {
    const g = new THREE.Group();
    const s = Math.max(p.sizeM || 0.5, 0.1), h = Math.max(p.heightM || 0.8, 0.05);
    // Ancho (de lado) y fondo (hacia donde mira), F6.21.3.
    const w = Math.max(p.widthM || s, 0.1), d = Math.max(p.depthM || s, 0.1);
    const leg = (x, z, top) => {
      const m = new THREE.Mesh(new THREE.CylinderGeometry(0.025, 0.025, top, 8), mat);
      m.position.set(x, top / 2, z);
      return m;
    };
    switch (p.type) {
      case 'table': {
        const t = Math.min(0.05, h * 0.1), ex = w / 2 - 0.06, ez = d / 2 - 0.06;
        g.add(box(w, t, d, mat, 0, h - t / 2));
        for (const [x, z] of [[-ex, -ez], [ex, -ez], [-ex, ez], [ex, ez]]) g.add(leg(x, z, h - t));
        break;
      }
      case 'chair': {
        const seat = Math.min(0.46, h * 0.58), ex = w / 2 - 0.04, ez = d / 2 - 0.04;
        g.add(box(w, 0.05, d, mat, 0, seat));
        g.add(box(w, h - seat, 0.05, mat, 0, seat + (h - seat) / 2, d / 2 - 0.025));
        for (const [x, z] of [[-ex, -ez], [ex, -ez], [-ex, ez], [ex, ez]]) g.add(leg(x, z, seat));
        break;
      }
      case 'sofa': {
        const seat = Math.min(0.45, h * 0.55);
        g.add(box(w, seat, d, mat));
        g.add(box(w, h - seat, 0.18, mat, 0, seat + (h - seat) / 2, d / 2 - 0.09));
        g.add(box(0.16, seat + 0.18, d, mat, -w / 2 + 0.08, (seat + 0.18) / 2));
        g.add(box(0.16, seat + 0.18, d, mat, w / 2 - 0.08, (seat + 0.18) / 2));
        break;
      }
      case 'bed': {
        const top = Math.min(0.55, h);
        g.add(box(w, top, d, mat));
        g.add(box(w, Math.max(h, top + 0.4) - top, 0.08, mat, 0, top + (Math.max(h, top + 0.4) - top) / 2, d / 2 - 0.04));
        break;
      }
      case 'vehicle': {
        const w = Math.max(s * 0.42, 0.6), body = h * 0.55;
        g.add(box(w, body, s, mat, 0, body / 2 + 0.15));
        g.add(box(w * 0.92, h - body - 0.15, s * 0.5, mat, 0, body + 0.15 + (h - body - 0.15) / 2, s * 0.05));
        break;
      }
      case 'tree': {
        const crown = Math.min(s / 2, h * 0.45);
        const trunk = new THREE.Mesh(new THREE.CylinderGeometry(0.06 + s * 0.03, 0.09 + s * 0.04, h - crown, 10), new THREE.MeshStandardMaterial({ color: 0x6b5340, roughness: 0.9 }));
        trunk.position.y = (h - crown) / 2;
        const top = new THREE.Mesh(new THREE.SphereGeometry(crown, 16, 12), mat);
        top.position.y = h - crown;
        g.add(trunk, top);
        break;
      }
      case 'rock': {
        const r = new THREE.Mesh(new THREE.DodecahedronGeometry(s / 2, 0), mat);
        r.scale.y = h / s;
        r.position.y = h / 2;
        g.add(r);
        break;
      }
      case 'rectangle':
        boxShape(g, p.shape, w, h, d, mat, !!p.bottles, p.curve);
        break;
      default:
        g.add(box(w, h, d, mat));
    }
    return g;
  }

  // Vidrio de botella: verde, ámbar y transparente (CA.8).
  const bottleGlass = [0x2f6b3a, 0x7a4a1c, 0xcfe3e6].map((c) => new THREE.MeshStandardMaterial({
    color: c, roughness: 0.08, metalness: 0.1, transparent: true, opacity: 0.55,
  }));

  // Una fila de botellas a lo largo de x, de pie sobre y0.
  function bottleRow(g, w, y0, z, maxH) {
    const hgt = Math.min(0.32, maxH);
    if (hgt < 0.12) return;
    const n = Math.floor((w - 0.06) / 0.11);
    for (let i = 0; i < n; i++) {
      const glass = bottleGlass[(i * 7 + Math.floor(y0 * 10)) % bottleGlass.length];
      const body = new THREE.Mesh(new THREE.CylinderGeometry(0.038, 0.038, hgt * 0.65, 10), glass);
      const neck = new THREE.Mesh(new THREE.CylinderGeometry(0.013, 0.03, hgt * 0.35, 8), glass);
      const x = -w / 2 + 0.08 + i * 0.11;
      body.position.set(x, y0 + hgt * 0.325, z);
      neck.position.set(x, y0 + hgt * 0.65 + hgt * 0.175, z);
      g.add(body, neck);
    }
  }

  // Formas del rectángulo (CA.7–CA.8).
  // Marco de la pieza: x a lo ancho, +z hacia atrás (el lado contrario al
  // que mira en la planta). Los clientes de la barra y el frente de la
  // estantería quedan hacia −z, donde apunta la pieza.
  function boxShape(g, shape, w, h, d, mat, bottles, curve) {
    if (shape === 'bar') {
      // La barra sigue su eje: recta, o curvada hacia atrás hasta la pared.
      const path = (curve && curve.path && curve.path.length > 1)
        ? curve.path : [[-w / 2, 0], [w / 2, 0]];
      const top = 0.05, over = Math.min(0.12, d * 0.25);
      const ang = [];
      for (let i = 0; i + 1 < path.length; i++) {
        ang.push(Math.atan2(path[i + 1][1] - path[i][1], path[i + 1][0] - path[i][0]));
      }
      // Lo que se alarga cada tramo para cerrar la junta por fuera.
      const joint = (i) => {
        if (i < 0 || i + 1 >= ang.length) return 0;
        let t = Math.abs(ang[i + 1] - ang[i]);
        if (t > Math.PI) t = 2 * Math.PI - t;
        return d / 2 * Math.tan(t / 2);
      };
      for (let i = 0; i + 1 < path.length; i++) {
        const a = path[i], b = path[i + 1];
        const len = Math.hypot(b[0] - a[0], b[1] - a[1]);
        if (len < 1e-4) continue;
        const ea = joint(i - 1), eb = joint(i);
        const L = len + ea + eb;
        const s = new THREE.Group();
        // Centro del tramo, corrido por las juntas.
        const shift = (eb - ea) / 2;
        s.position.set((a[0] + b[0]) / 2 + Math.cos(ang[i]) * shift, 0,
          (a[1] + b[1]) / 2 + Math.sin(ang[i]) * shift);
        s.rotation.y = -ang[i];
        const ends = path.length === 2 ? 0.04 : 0;
        s.add(box(L, h - top, d - over, mat, 0, (h - top) / 2, over / 2));
        s.add(box(L + ends, top, d, dark, 0, h - top / 2, 0));
        // Reposapiés.
        const rail = new THREE.Mesh(new THREE.CylinderGeometry(0.02, 0.02, L, 8), dark);
        rail.rotation.z = Math.PI / 2;
        rail.position.set(0, 0.22, -(d / 2 - over + 0.06));
        s.add(rail);
        if (bottles && len > 0.3) bottleRow(s, len, h, d / 2 - 0.1, 0.32);
        g.add(s);
      }
      return;
    }
    if (shape === 'shelf') {
      const t = 0.025, n = Math.max(2, Math.round(h / 0.42));
      g.add(box(t, h, d, mat, -w / 2 + t / 2, h / 2, 0));
      g.add(box(t, h, d, mat, w / 2 - t / 2, h / 2, 0));
      g.add(box(w, h, 0.015, mat, 0, h / 2, d / 2 - 0.0075));
      const gap = h / n;
      for (let k = 0; k <= n; k++) {
        const y = Math.min(k * gap, h - t / 2);
        g.add(box(w - 2 * t, t, d, mat, 0, y + t / 2, 0));
        if (bottles && k < n) bottleRow(g, w - 2 * t, y + t, 0, gap - t - 0.03);
      }
      return;
    }
    g.add(box(w, h, d, mat));
  }

  // ── Etiquetas ────────────────────────────────────────────────────────
  // Un cartel con el nombre, siempre de cara a la cámara y por encima de
  // lo demás. Con «Nombres» se ven todos; si no, solo el del seleccionado.
  // Alto de una etiqueta en pantalla, en píxeles: igual de cerca que de
  // lejos, también en una nave de 40 m vista entera.
  const LABEL_PX = 22;
  const LABEL_MAX = 32;

  function makeLabel(text, cat) {
    if (text.length > LABEL_MAX) text = text.slice(0, LABEL_MAX - 1).trimEnd() + '…';
    const c = document.createElement('canvas');
    const g = c.getContext('2d');
    const font = '600 30px -apple-system, system-ui, Segoe UI, sans-serif';
    g.font = font;
    const w = Math.ceil(g.measureText(text).width) + 36;
    c.width = w; c.height = 52;
    g.font = font;
    g.fillStyle = 'rgba(16,20,24,0.82)';
    const r = 12;
    g.beginPath();
    g.moveTo(r, 0); g.lineTo(w - r, 0); g.quadraticCurveTo(w, 0, w, r);
    g.lineTo(w, 52 - r); g.quadraticCurveTo(w, 52, w - r, 52);
    g.lineTo(r, 52); g.quadraticCurveTo(0, 52, 0, 52 - r);
    g.lineTo(0, r); g.quadraticCurveTo(0, 0, r, 0);
    g.fill();
    g.fillStyle = palette[cat] || '#9aa0a6';
    g.fillRect(0, 10, 7, 32);
    g.fillStyle = '#f2f4f6';
    g.textBaseline = 'middle';
    g.fillText(text, 20, 27);
    const tx = new THREE.CanvasTexture(c);
    tx.colorSpace = THREE.SRGBColorSpace;
    const sprite = new THREE.Sprite(new THREE.SpriteMaterial({ map: tx, depthTest: false, transparent: true, sizeAttenuation: false }));
    sprite.userData.aspect = w / 52;
    sprite.renderOrder = 10;
    return sprite;
  }

  // Sin atenuación, el tamaño del cartel va en fracción de la vista: se
  // recalcula con la cámara (perspectiva u ortográfica) y la ventana.
  function scaleLabels() {
    if (!labels.length) return;
    const { h } = size();
    const view = cam.isPerspectiveCamera
      ? 2 * Math.tan((cam.fov * Math.PI / 180) / 2)
      : (cam.top - cam.bottom) / cam.zoom;
    const s = LABEL_PX / Math.max(h, 1) * view;
    for (const l of labels) if (l.visible) l.scale.set(s * l.userData.aspect, s, 1);
  }

  function addLabel(id, name, cat, pos) {
    if (!id || !name) return;
    const sprite = makeLabel(String(name), cat);
    sprite.position.copy(pos);
    sprite.userData.id = id;
    labels.push(sprite);
    labelsGroup.add(sprite);
  }

  // En «Maqueta», una línea de puntos de cada foco al suelo con su altura
  // (CA.1): es lo que hace falta para colocarlo bien.
  const guideMat = new THREE.LineDashedMaterial({ color: 0xf2c14e, dashSize: 0.12, gapSize: 0.08, transparent: true, opacity: 0.85 });
  function heightGuides(sc) {
    const ground = (sc.environment && sc.environment.groundM) || 0;
    for (const f of sc.fixtures || []) {
      const h = f.pos[2] - ground;
      if (h < 0.4) continue;
      const g = new THREE.BufferGeometry().setFromPoints([V(f.pos[0], f.pos[1], f.pos[2]), V(f.pos[0], f.pos[1], ground)]);
      const line = new THREE.Line(g, guideMat);
      line.computeLineDistances();
      L.fixtures.add(line);
      const sprite = makeLabel(h.toFixed(1).replace('.', ',') + ' m', 'light');
      sprite.position.copy(V(f.pos[0], f.pos[1], ground + h / 2));
      sprite.userData.id = 'h:' + f.id;
      sprite.userData.layer = 'fixtures';
      labels.push(sprite);
      labelsGroup.add(sprite);
    }
  }

  function updateLabels() {
    for (const l of labels) {
      const layerShown = l.userData.layer ? shown[l.userData.layer] !== false : true;
      // Solo el cartel (y la altura) de lo seleccionado; con «Nombres»,
      // todos. En la maqueta salían todos y se amontonaban (UI.10).
      const picked = selectedId != null &&
        (l.userData.id === selectedId || l.userData.id === 'h:' + selectedId);
      l.visible = layerShown && (showNames || picked);
    }
  }

  // Al quitar la escena anterior, three.js tira los programas que se quedan
  // sin material y los vuelve a compilar con la nueva: medio segundo por cada
  // cambio. Se guardan para la siguiente, que casi siempre lleva los mismos;
  // hasta un tope, y de ahí en adelante, como antes.
  const KEPT = navigator.maxTouchPoints > 1 ? 60 : 160;
  let kept = 0;
  function keepPrograms() {
    for (const p of renderer.info.programs) {
      if (p.irisKept || kept >= KEPT) continue;
      p.irisKept = true;
      p.usedTimes++;
      kept++;
    }
  }

  function load(sc) {
    keepPrograms();
    dispose(root);
    dispose(labelsGroup);
    labelsGroup.clear();
    labels = [];
    scene.remove(root);
    root = new THREE.Group();
    scene.add(root);
    const keep = selectedId;
    cones = []; roofs = []; picks = []; terrainMeshes.length = 0;
    highlight(null);
    selectedId = keep;
    L = {};
    for (const name of LAYERS) {
      L[name] = new THREE.Group();
      L[name].visible = shown[name];
      root.add(L[name]);
    }

    lastScene = sc;
    palette = sc.palette || {};
    matDefs = Object.assign({ [RAW_WALL]: rawWallDef }, sc.materials);
    looks = [];
    // Un material cambiado en IRIS se reconstruye.
    for (const [id, m] of archMats) {
      if (JSON.stringify(matDefs[id] || null) !== m.def) archMats.delete(id);
    }
    // Luz real (F6.21.4): con la exposición de la cámara de IRIS, los focos
    // en candelas, el sol en lux y todo multiplicado por la misma escala que
    // usa el fotómetro, así que un foco al 50 % se ve la mitad. Sin nada
    // encendido (o con «Luz de trabajo») se ve con la luz de siempre.
    const anyLit = (sc.fixtures || []).some((f) => f.on && f.source && f.source.cd > 0);
    const env = (sc.environment && sc.environment.kind) || 'interior';
    clearView = sc.lightMode === 'work';
    const physical = !!(sc.exposure && sc.exposure.scale > 0 && sc.lightMode !== 'work' &&
      (anyLit || sc.sun || (sc.sky && sc.sky.day && sc.sky.lux > 0 && env !== 'studio')));
    // Fondo según el entorno (F6.21.1): plató negro, exterior con cielo.
    scene.background = new THREE.Color(
      clearView ? (env === 'studio' ? '#3a3d42' : '#c9d1d9')
        : env === 'studio' ? '#050505'
        : env === 'exterior' ? (sc.sun ? '#9cbfdf' : '#0b1020')
        : baseBg);
    const k = physical ? sc.exposure.scale : 1;
    physicalLights = physical;
    // Con luz de verdad, el cielo calculado; y el rebote, si está puesto.
    const skyOn = physical && env !== 'studio';
    const bounce = physical && giReady && sc.bounce !== false;
    wetNow = !!(wetReady && bounce && sc.environment && ['wet', 'puddles'].includes(sc.environment.wet));
    const age = (physical && !clearView && sc.environment && { used: 0.55, old: 1 }[sc.environment.wear]) || 0;
    ageNow = wetReady && age > 0;
    wetUniforms.irisAge.value = age;
    const horizon = skyOn ? setSky(sc, k) : new THREE.Color(0, 0, 0);
    domeOn = skyOn;
    if (skyOn) scene.background = horizon.clone();
    const skyLux = skyOn ? skyOf(sc).lux || 0 : 0;
    if (physical) {
      // Cielo de día (aprox. un cuarto del sol) o un poco de rebote de noche.
      // En un plató, solo los focos.
      // Con el rebote, el cielo entra por donde se ve y no hace falta relleno.
      if (env !== 'studio' && !bounce) {
        root.add(new THREE.HemisphereLight(0xdfe8f0, 0x3a3328, Math.max(skyLux, 0.5) * k));
        root.add(new THREE.AmbientLight(0xffffff, 0.2 * k));
      }
    } else if (clearView) {
      // Luz de maqueta: todo se ve y nada se quema. Lo que mira arriba recibe
      // en total algo menos de 1 (un blanco no llega a saturar) y cada cara
      // de una pared recibe distinto, para que se lean los volúmenes.
      root.add(new THREE.HemisphereLight(0xffffff, 0x55524c, power(0.42)));
      root.add(new THREE.AmbientLight(0xffffff, power(0.1)));
      const work = new THREE.DirectionalLight(0xffffff, power(0.42));
      work.position.set(4, 10, 6);
      const fill = new THREE.DirectionalLight(0xffffff, power(0.14));
      fill.position.set(-6, 4, -3);
      root.add(work, fill);
    } else {
      root.add(new THREE.HemisphereLight(0xdfe8f0, 0x3a3328, power(sc.sun ? 0.6 : 0.38)));
      root.add(new THREE.AmbientLight(0xffffff, power(0.12)));
    }
    applyTone();
    post({ type: 'lightMode', physical, ev100: physical ? sc.exposure.ev100 : null });

    // Niebla o humo (F6.21.2): espesa la escena y hace visibles los haces.
    const fog = sc.fog && sc.fog.pct > 0 ? sc.fog : null;
    const fogAmount = fog ? fog.pct / 100 : 0;
    if (fog) {
      const perM = { haze: 0.06, smoke: 0.14, exterior: 0.03 }[fog.kind] || 0.06;
      const light = fog.day && env !== 'studio';
      // De día la bruma lleva el color y el brillo del cielo de esa hora.
      const color = light && skyOn ? horizon.clone().lerp(new THREE.Color(1, 1, 1).multiplyScalar((skyLux + (sc.sun ? sc.sun.lux * sc.sun.dir[2] : 0)) * k / Math.PI), 0.35) : new THREE.Color(light ? 0xc9ced6 : 0x24272d);
      scene.fog = new THREE.FogExp2(color, perM * fogAmount);
      airUniforms.irisAirSun.value.set(1, 1, 1);
      airUniforms.irisAirAway.value.set(1, 1, 1);
      dome.material.uniforms.fogColor2.value.set(color.r, color.g, color.b);
      dome.material.uniforms.fogMix.value = Math.min(1, fogAmount * 1.6);
    } else {
      // Sin niebla, el aire: a cientos de metros todo se va al color del cielo.
      // El suelo llega a 750 m y ahí ya no se distingue de él.
      scene.fog = skyOn ? new THREE.FogExp2(horizon, 0.0027) : null;
      dome.material.uniforms.fogMix.value = 0;
    }

    // Lo que ocupa la escena, para el suelo y la cámara.
    const box = new THREE.Box3();
    const grow = (x, y, z) => box.expandByPoint(V(x, y, z || 0));
    (sc.halls || []).forEach((h) => h.outline.forEach((p) => grow(p[0], p[1], 0)));
    (sc.surfaces || []).forEach((s) => s.outline.forEach((p) => grow(p[0], p[1], 0)));
    (sc.solids || []).forEach((s) => s.outline.forEach((p) => grow(p[0], p[1], s.z1 || 0)));
    (sc.stairs || []).forEach((s) => { for (let i = 0; i + 2 < s.tris.length; i += 9) grow(s.tris[i], s.tris[i + 1], s.tris[i + 2]); });
    (sc.sweeps || []).forEach((s) => { for (let i = 0; i + 2 < s.tris.length; i += 9) grow(s.tris[i], s.tris[i + 1], s.tris[i + 2]); });
    // Del terreno basta lo más bajo y lo más alto de cada esquina.
    let groundLow = 0;
    (sc.terrains || []).forEach((t) => { for (let i = 0; i + 2 < t.tris.length; i += 3) { if (i % 90 === 0) grow(t.tris[i], t.tris[i + 1], t.tris[i + 2]); groundLow = Math.min(groundLow, t.tris[i + 2]); } });
    (sc.walls || []).forEach((w) => w.points.forEach((p, i) => grow(p[0], p[1], (w.z0 || 0) + w.tops[i])));
    (sc.trusses || []).forEach((t) => { grow(t.from[0], t.from[1], t.z); grow(t.to[0], t.to[1], t.z); });
    (sc.fixtures || []).forEach((f) => grow(f.pos[0], f.pos[1], f.pos[2]));
    (sc.pillars || []).forEach((p) => grow(p.at[0], p.at[1], p.heightM));
    (sc.people || []).forEach((p) => grow(p.at[0], p.at[1], 1.8));
    (sc.cameras || []).forEach((p) => grow(p.at[0], p.at[1], 1.6));
    (sc.props || []).forEach((p) => grow(p.at[0], p.at[1], (p.z0 || 0) + (p.heightM || 0.8)));
    const empty = box.isEmpty();
    msg.style.display = empty ? 'grid' : 'none';
    msg.textContent = 'La planta está vacía. Crea una nave con «Nave» en la paleta, o dibuja paredes, truss y luces: aparecerán aquí.';
    if (empty) box.set(V(-5, -5, 0), V(5, 5, 3));

    const c = box.getCenter(new THREE.Vector3());
    const sz = box.getSize(new THREE.Vector3());
    const span = Math.max(sz.x, sz.z, 6);
    // Suelo: gris neutro en plató, del terreno elegido fuera y, mucho más
    // grande, hasta el horizonte.
    const floorColor = clearView ? 0x5d6166
      : env === 'studio' ? 0x767676
      : env === 'exterior' ? ((sc.environment && sc.environment.groundRgb) || 0x4f6b35)
      : 0x8a8378;
    const floorSpan = env === 'studio' || clearView ? span + 30 : span + 1500;
    const floorArch = !clearView && env === 'exterior' ? archMaterial(sc.environment.groundMat, false) : null;
    const floorMat = floorArch ? worn(floorArch.clone()) : new THREE.MeshStandardMaterial({ color: floorColor, roughness: 0.95 });
    if (ageNow) floorMat.defines.IRIS_WEAR = '';
    // Las coordenadas, las del set: la textura no se mueve al crecer la planta.
    const floorGeo = new THREE.PlaneGeometry(floorSpan, floorSpan).translate(c.x, -c.z, 0);
    const floor = new THREE.Mesh((floorArch && boxUV(floorGeo, floorArch)) || floorGeo, floorMat);
    floor.rotation.x = -Math.PI / 2;
    // Bajo el terreno más hondo (el fondo del mar), para no taparlo.
    // Si no hay terreno hundido, justo a cota cero, donde pisan paredes y
    // personas; lo que se dibuja a esa cota gana siempre al suelo.
    floor.position.set(0, groundLow < 0 ? groundLow - 0.05 : clearView ? -0.01 : 0, 0);
    floor.material.polygonOffset = true;
    floor.material.polygonOffsetFactor = 2;
    floor.material.polygonOffsetUnits = 4;
    root.add(floor);
    const grid = new THREE.GridHelper(Math.ceil(span + 30), Math.ceil(span + 30), 0x6d7378, 0x7f858a);
    grid.position.set(c.x, 0, c.z);
    grid.material.transparent = true;
    grid.material.opacity = 0.55;
    // La cuadrícula es para medir: con luz, el suelo va sin marcas.
    grid.visible = clearView;
    floorGrid = grid;
    root.add(grid);

    (sc.halls || []).forEach(addHall);
    (sc.walls || []).forEach(addWall);
    if (physical) (sc.ceilings || []).forEach(addCeiling);
    (sc.surfaces || []).forEach(addSurface);
    (sc.solids || []).forEach(addSolid);
    (sc.stairs || []).forEach(addStair);
    // Barridos (AM.5): como la escalera, triángulos ya hechos por IRIS.
    (sc.sweeps || []).forEach(addStair);
    (sc.terrains || []).forEach(addTerrain);
    (sc.drapes || []).forEach(addDrape);

    for (const p of sc.pillars || []) {
      const h = p.heightM, z0 = p.z0 || 0;
      const geo = p.shape === 'round' ? new THREE.CylinderGeometry(p.sizeM / 2, p.sizeM / 2, h, 16) : new THREE.BoxGeometry(p.sizeM, h, p.sizeM);
      const m = new THREE.Mesh(geo, new THREE.MeshStandardMaterial({ color: 0xa9b0b6, metalness: 0.3, roughness: 0.6 }));
      m.position.copy(V(p.at[0], p.at[1], z0 + h / 2));
      // Un pilar cuadrado, girado como en la planta (AM.4).
      if (p.rotDeg) m.rotation.y = -p.rotDeg * Math.PI / 180;
      m.userData.id = p.id; m.userData.movable = true; m.userData.dragY = z0; m.userData.liftable = true; picks.push(m);
      tagPiece(m, p);
      L.pillars.add(m);
    }

    const trussById = {};
    for (const t of sc.trusses || []) {
      trussById[t.id] = t;
      L.rig.add(trussOf(t.from, t.to, t.z, t.profile, (t.sizeCm - 1) / 100, false, t.id));
    }

    const chain = new THREE.LineDashedMaterial({ color: 0x444444, dashSize: 0.06, gapSize: 0.04 });
    for (const r of sc.rigging || []) {
      const t = trussById[r.truss];
      const s = t ? (t.sizeCm - 1) / 100 : 0.29;
      const z = t ? t.z : 4;
      // Color por carga: verde holgado, ámbar al límite, rojo pasado.
      const ratio = r.loadKg !== undefined ? r.loadKg / Math.max(r.wllKg || 500, 1) : null;
      const loadMat = ratio === null ? null : new THREE.MeshStandardMaterial({ color: ratio > 1 ? 0xd9412b : ratio > 0.8 ? 0xe8a33c : 0x3f9b5f, roughness: 0.6 });
      if (r.type === 'motor') {
        const m = new THREE.Mesh(new THREE.BoxGeometry(0.26, 0.42, 0.26), loadMat || dark);
        m.position.copy(V(r.at[0], r.at[1], z + s + 0.26));
        m.userData.id = r.id; m.userData.movable = true; m.userData.dragY = z + s; picks.push(m);
        L.rig.add(m);
        const ln = new THREE.Line(new THREE.BufferGeometry().setFromPoints([V(r.at[0], r.at[1], z + s + 0.47), V(r.at[0], r.at[1], z + s + 2)]), chain);
        ln.computeLineDistances();
        L.rig.add(ln);
      } else {
        const z0 = r.z0 || 0;
        const tower = trussOf([r.at[0], r.at[1]], null, z + s + 0.25, 'square', 0.29, true, r.id);
        tower.position.y += z0;
        L.rig.add(tower);
        const base = new THREE.Mesh(new THREE.BoxGeometry(0.9, 0.05, 0.9), dark);
        base.position.copy(V(r.at[0], r.at[1], z0 + 0.025));
        L.rig.add(base);
        const sleeve = new THREE.Mesh(new THREE.BoxGeometry(0.42, 0.5, 0.42), loadMat || steel);
        sleeve.position.copy(V(r.at[0], r.at[1], z + s / 2));
        L.rig.add(sleeve);
      }
    }

    // Luces: el cuerpo, su cono y, hasta un máximo, luz de verdad.
    const fixtures = sc.fixtures || [];
    // Cuáles alumbran de verdad cuando no caben todas: primero los focos
    // (los más fuertes antes) y, con lo que sobre, las prácticas y farolas
    // repartidas a lo largo. Antes se cogían repartidas sin mirar cuál
    // era, y un foco clave (el rojo de un plano) se quedaba sin luz.
    const maxLights = lightBudget;
    let lit = 0;
    const chosen = new Set();
    {
      const practical = f => f.shape === 'lamp' || f.shape === 'practical';
      const cd = f => (f.source && f.source.cd) || (f.watts || 0) / 10;
      const on = clearView ? [] : fixtures.map((f, i) => i).filter(i => fixtures[i].on);
      const keys = on.filter(i => !practical(fixtures[i]))
        .sort((x, y) => cd(fixtures[y]) - cd(fixtures[x]));
      const lamps = on.filter(i => practical(fixtures[i]));
      // Mirando por una cámara (el VF), antes que nada lo que alumbra o se
      // ve en su encuadre: un foco que da al sujeto o una farola en plano.
      const inFrame = frameTest(sc);
      for (const i of keys) if (inFrame(fixtures[i]) && chosen.size < maxLights) chosen.add(i);
      for (const i of lamps) if (inFrame(fixtures[i]) && chosen.size < maxLights) chosen.add(i);
      for (const i of keys) if (chosen.size < maxLights) chosen.add(i);
      const room = maxLights - chosen.size;
      if (room > 0) {
        const st = Math.max(1, lamps.length / room);
        for (let k = 0; k < lamps.length && chosen.size < maxLights; k += st) chosen.add(lamps[Math.floor(k)]);
      }
      litInfo = { lit: chosen.size, on: on.length };
    }
    // Las paredes, el grip y los escaneos paran la luz (G.1): sin sombra, un
    // foco atraviesa la pared. La dan los que más cuentan, en el mismo orden
    // en que se eligen arriba; se pintan una vez y se guardan mientras nada
    // se mueva (shadowsDirty). Cada una gasta una textura: caben las que deja
    // el equipo (16) quitando las del material, los perfiles IES, el sol y,
    // con rebote, las sondas, la sombra de contacto, los reflejos y el del agua.
    const iesOn = [...chosen].filter((i) => Array.isArray(fixtures[i].ies) && fixtures[i].ies.length > 2 && (fixtures[i].beamDeg || 360) < 180).length;
    const metalMaps = Object.values(sc.materials || {}).some((d) => d && d.tex && d.tex.metalMap) || !!((sc.props || []).length || (sc.assets || []).length || (sc.scans || []).length);
    const shadowRoom = Math.min(renderer.capabilities.maxTextures, 16) - 4 - ((sc.soft || []).length ? 2 : 0) - (metalMaps ? 1 : 0);
    const maxShadows = Math.max(0, Math.min(
      navigator.maxTouchPoints > 1 && !(sc.grip || []).length ? 4 : 8,
      shadowRoom - iesOn - (sc.sun ? 1 : 0) - (bounce ? 3 : 0) - (wetNow ? 1 : 0)));
    const shadowed = new Set();
    let cubes = 0;
    for (const i of chosen) {
      if (shadowed.size >= maxShadows) break;
      // Las de un tubo son seis mapas: pocas.
      const cube = (fixtures[i].beamDeg || 360) >= 180;
      if (cube && cubes >= 3) continue;
      if (cube) cubes++;
      shadowed.add(i);
    }
    fixtures.forEach((f, i) => {
      const col = lightColor(f, 3200);
      const p = V(f.pos[0], f.pos[1], f.pos[2]), a = V(f.aim[0], f.aim[1], f.aim[2]);
      const dir = new THREE.Vector3().subVectors(a, p).normalize();
      const body = fixtureBody(f, col, a);
      body.position.copy(p);
      if (body.userData.lookAt) body.lookAt(a);
      body.name = (f.name || 'Foco') + ' · ' + f.id;
      body.userData.id = f.id; body.userData.movable = true; body.userData.dragY = p.y; body.userData.aim = a.clone(); body.userData.liftable = true; picks.push(body);
      L.fixtures.add(body);
      if (!f.on || clearView) return;
      if (chosen.has(i)) {
        lit++;
        const half = clamp((f.beamDeg || 60) / 2, 5, 80) * Math.PI / 180;
        // Lo que alumbra a todo alrededor (un tubo, una bombilla) es una luz
        // puntual, no un foco.
        if ((f.beamDeg || 360) >= 180) {
          const pl = physical
            ? new THREE.PointLight(col, ((f.source && f.source.cd) || 0) * k, 0, 2)
            : new THREE.PointLight(col, power(0.4 + (f.watts || 100) / 2400), 12, LEGACY_DECAY);
          pl.position.copy(p);
          const tubeM = f.shape === 'tube' ? f.lengthM || (f.source && f.source.sizeM) || 0 : 0;
          if (physical && tubesReady && tubeM > 0.05) {
            const ax = f.axis || [0, 0, 1];
            makeTube(pl, V(ax[0], ax[1], ax[2]).normalize(), tubeM);
          }
          pl.userData.sizeM = 0.05;
          if (shadowed.has(i)) {
            pl.castShadow = true;
            pl.shadow.mapSize.set(512, 512);
            pl.shadow.camera.near = 0.05;
            pl.shadow.camera.far = TUBE_REACH;
            pl.shadow.camera.updateProjectionMatrix();
            pl.shadow.bias = biasFor(pl.shadow.camera, -0.0005);
          }
          root.add(pl);
          return;
        }
        const sl = physical
          ? new THREE.SpotLight(col, ((f.source && f.source.cd) || 0) * k, 0, half, 0.45, 2)
          : new THREE.SpotLight(col, power(0.6 + (f.watts || 500) / 1600), 0, half, 0.45, LEGACY_DECAY);
        sl.position.copy(p);
        sl.target.position.copy(a);
        if (Array.isArray(f.ies) && f.ies.length > 2) {
          sl.angle = iesHalf(f.ies);
          sl.penumbra = 0;
          sl.map = iesTexture(f.ies);
        }
        sl.userData.sizeM = (f.source && f.source.sizeM) || 0.3;
        if (shadowed.has(i)) {
          sl.castShadow = true;
          sl.shadow.mapSize.set(1024, 1024);
          sl.shadow.camera.near = 0.2;
          sl.shadow.camera.far = 80;
          sl.shadow.bias = biasFor(sl.shadow.camera, -0.0008);
          // Más grande la fuente, más blando el borde.
          sl.shadow.radius = clamp(sl.userData.sizeM * 150 / (Math.max(p.distanceTo(a), 1) * Math.tan(half)), 1, 4);
        }
        root.add(sl);
        root.add(sl.target);
      }
      if ((f.beamDeg || 360) >= 180) return;
      if (f.shape === 'tube') return;
      const t = Math.min(p.distanceTo(a), 14);
      const half = clamp((f.beamDeg || 60) / 2, 4, 62) * Math.PI / 180;
      const cg = new THREE.ConeGeometry(t * Math.tan(half), t, 36, 1, true);
      cg.translate(0, -t / 2, 0);
      // Con niebla, el haz se ve más (hasta unas tres veces) y aparece
      // aunque los conos estén quitados: es lo que se vería en el set. Con
      // luz real, más fuerte cuanto más candelas tiene el foco para la
      // exposición de la cámara.
      const lvl = physical
        ? clamp(Math.sqrt((((f.source && f.source.cd) || 0) * k) / 0.104) * 0.5, 0.25, 2.5)
        : 1;
      const beamOpacity = (f.beamDeg > 80 ? 0.05 : 0.11) * (1 + 2 * fogAmount) * lvl;
      const cone = new THREE.Mesh(cg, beamMaterial(col, beamOpacity, t));
      cone.position.copy(p);
      cone.quaternion.setFromUnitVectors(new THREE.Vector3(0, -1, 0), dir);
      cone.userData.haze = fogAmount > 0;
      cone.visible = showCones || cone.userData.haze;
      cones.push(cone);
      root.add(cone);
    });

    const skin = new THREE.MeshStandardMaterial({ color: 0xdedad3, roughness: 0.8 });
    // Un maniquí con su postura (de pie, sentado o tumbado), mirando hacia
    // +Z de su grupo; luego se gira hacia donde mira el actor (F6.1.9b).
    function limb(len, r, from, dirV) {
      const m = new THREE.Mesh(new THREE.CylinderGeometry(r, r * 0.85, len, 8), skin);
      const d = dirV.clone().normalize();
      m.position.copy(from).addScaledVector(d, len / 2);
      m.quaternion.setFromUnitVectors(new THREE.Vector3(0, 1, 0), d);
      return m;
    }
    function figure(pose, seatM) {
      const g = new THREE.Group();
      const up = new THREE.Vector3(0, 1, 0), down = new THREE.Vector3(0, -1, 0);
      const fwd = new THREE.Vector3(0, 0, 1);
      const P = (x, y, z) => new THREE.Vector3(x, y, z);
      if (pose === 'lie') {
        const y = (seatM || 0) + 0.12;
        // La cabeza hacia el cabecero (detrás), los pies hacia delante.
        g.add(limb(0.62, 0.17, P(0, y, -0.62), fwd));
        const hd = new THREE.Mesh(new THREE.SphereGeometry(0.12, 12, 10), skin);
        hd.position.set(0, y, -0.76);
        g.add(hd);
        for (const x of [-0.09, 0.09]) g.add(limb(0.85, 0.065, P(x, y, 0), fwd));
        for (const x of [-0.24, 0.24]) g.add(limb(0.6, 0.045, P(x, y, -0.55), fwd));
        return g;
      }
      if (pose === 'sit') {
        const s = seatM || 0.45;
        const hip = s + 0.08;
        // Muslos hacia delante, piernas abajo, tronco y cabeza.
        for (const x of [-0.1, 0.1]) {
          g.add(limb(0.44, 0.075, P(x, hip, -0.05), fwd));
          g.add(limb(hip, 0.06, P(x, hip, 0.39), down));
        }
        g.add(limb(0.6, 0.17, P(0, hip, -0.08), up));
        const hd = new THREE.Mesh(new THREE.SphereGeometry(0.12, 12, 10), skin);
        hd.position.set(0, hip + 0.74, -0.06);
        g.add(hd);
        for (const x of [-0.23, 0.23]) g.add(limb(0.55, 0.045, P(x, hip + 0.55, -0.06), P(0, -0.7, 0.6)));
        return g;
      }
      for (const x of [-0.1, 0.1]) g.add(limb(0.86, 0.07, P(x, 0, 0), up));
      g.add(limb(0.6, 0.17, P(0, 0.86, 0), up));
      const hd = new THREE.Mesh(new THREE.SphereGeometry(0.12, 12, 10), skin);
      hd.position.y = 1.6;
      g.add(hd);
      for (const x of [-0.23, 0.23]) g.add(limb(0.62, 0.045, P(x, 0.84, 0), up));
      return g;
    }
    for (const q of sc.people || []) {
      const g = new THREE.Group();
      const f = figure(q.pose, q.seatM);
      if (q.dir) f.rotation.y = Math.atan2(q.dir[0], -q.dir[1]);
      g.add(f);
      g.position.copy(V(q.at[0], q.at[1], q.z0 || 0));
      g.userData.id = q.id; g.userData.movable = true; g.userData.dragY = q.z0 || 0; g.userData.liftable = true; picks.push(g);
      L.people.add(g);
    }
    for (const q of sc.cameras || []) {
      const g = new THREE.Group();
      // Una cámara de cine (UI.12): cuerpo, objetivo, matte box y visor,
      // con el eje óptico en el origen. lookAt apunta el +Z de un grupo
      // (no el −Z, que es solo en cámaras y luces): el cuerpo, hecho
      // mirando a −Z, se da la vuelta para que el objetivo mire al plano.
      const front = new THREE.Group();
      front.rotation.y = Math.PI;
      g.add(front);
      front.add(cameraBody());
      // A su altura, con su paneo y su inclinación (F6.22.4).
      const cz = (q.z0 || 0) + (q.z || 1.5);
      const tilt = (q.tiltDeg || 0) * Math.PI / 180;
      g.position.copy(V(q.at[0], q.at[1], cz));
      g.lookAt(V(q.at[0] + q.dir[0] * Math.cos(tilt), q.at[1] + q.dir[1] * Math.cos(tilt), cz + Math.sin(tilt)));
      // El trípode no se inclina con la cámara: se endereza al revés que
      // ella y baja hasta el suelo.
      const legs = tripodOf(cz - (q.z0 || 0));
      legs.quaternion.copy(g.quaternion).invert();
      g.add(legs);
      g.userData.legs = legs;
      // Lo que ve, como un cono fino de líneas (sale con «Conos de luz»).
      const view = viewConeOf((q.hfovDeg || 40) * Math.PI / 180, camAspect(q));
      view.visible = showCones;
      cones.push(view);
      front.add(view);
      g.userData.id = q.id; g.userData.cam = true; g.userData.movable = true; g.userData.dragY = q.z0 || 0; g.userData.rotatable = true; g.userData.liftable = true; picks.push(g);
      L.people.add(g);
    }
    for (const p of sc.props || []) {
      const thumb = p.thumb && thumbTex[p.thumb];
      // Con miniatura del asset, el bloque queda tenue y la foto va de
      // cartel, siempre de cara: el modelo real solo vive en Unreal.
      const mat = new THREE.MeshStandardMaterial({ color: catColor(p.cat), roughness: 0.75,
        transparent: !!thumb, opacity: thumb ? 0.18 : 1, depthWrite: !thumb });
      const g = propShape(p, mat);
      if (thumb) {
        const side = Math.max(p.sizeM || 0.5, p.heightM || 0.8) * 1.15;
        const card = new THREE.Sprite(new THREE.SpriteMaterial({ map: thumb, transparent: true }));
        card.scale.set(side, side, 1);
        card.position.y = side / 2;
        card.userData.thumb = true;
        g.add(card);
      }
      g.position.copy(V(p.at[0], p.at[1], p.z0 || 0));
      g.rotation.y = -(p.yawDeg || 0) * Math.PI / 180;
      g.name = (p.name || 'Pieza') + ' · ' + p.id;
      g.userData.id = p.id; g.userData.movable = true; g.userData.dragY = p.z0 || 0; g.userData.rotatable = true; g.userData.liftable = true; picks.push(g);
      L.props.add(g);
    }

    // Etiquetas: encima de cada pieza.
    const tag = (list, layer, at) => (list || []).forEach((it) => {
      const n = labels.length;
      addLabel(it.id, it.name, it.cat, at(it));
      if (labels.length > n) labels[labels.length - 1].userData.layer = layer;
    });
    tag(sc.fixtures, 'fixtures', (f) => V(f.pos[0], f.pos[1], f.pos[2] + 0.45));
    tag(sc.people, 'people', (q) => V(q.at[0], q.at[1], (q.z0 || 0) + 2.0));
    tag(sc.cameras, 'people', (q) => V(q.at[0], q.at[1], (q.z0 || 0) + (q.z || 1.5) + 0.45));
    tag(sc.props, 'props', (p) => V(p.at[0], p.at[1], (p.z0 || 0) + (p.heightM || 0.8) + 0.3));
    tag(sc.pillars, 'pillars', (p) => V(p.at[0], p.at[1], (p.z0 || 0) + p.heightM + 0.3));
    tag(sc.trusses, 'rig', (t) => V((t.from[0] + t.to[0]) / 2, (t.from[1] + t.to[1]) / 2, t.z + 0.75));
    tag(sc.rigging, 'rig', (r) => V(r.at[0], r.at[1], (trussById[r.truss] ? trussById[r.truss].z : 4) + 1.0));
    tag(sc.walls, 'walls', (w) => {
      const k = Math.floor((w.points.length - 1) / 2);
      const a = w.points[k], b = w.points[Math.min(k + 1, w.points.length - 1)];
      return V((a[0] + b[0]) / 2, (a[1] + b[1]) / 2, (w.z0 || 0) + Math.max(...w.tops) + 0.3);
    });
    tag(sc.drapes, 'drapes', (d) => {
      const m = d.samples[Math.floor(d.samples.length / 2)];
      return V(m.p[0], m.p[1], (d.z0 || 0) + m.top + 0.3);
    });
    tag(sc.scans, null, (q) => V(q.at[0], q.at[1], (q.z0 || 0) + 0.5));
    if (clearView) heightGuides(sc);
    updateLabels();

    // El sol, con sombras de lo que tapa (en «Claro», no).
    if (sc.sun && !clearView) {
      const d = sc.sun.dir;
      const sun = new THREE.DirectionalLight(
        cctColor(sc.sun.cct || 5400),
        physical ? (sc.sun.lux || 0) * k : power(1.5),
      );
      const reach = Math.max(sz.x, sz.z, 10) * 1.2;
      sun.position.copy(c).add(V(d[0], d[1], d[2]).multiplyScalar(reach * 2));
      sun.target.position.copy(c);
      sun.castShadow = true;
      const fine = navigator.maxTouchPoints > 1 ? 2048 : 4096;
      sun.shadow.mapSize.set(fine, fine);
      const sc2 = sun.shadow.camera;
      sc2.left = -reach; sc2.right = reach; sc2.top = reach; sc2.bottom = -reach;
      sc2.near = 0.5; sc2.far = reach * 5;
      // Medio texel hacia fuera: con el sol bajo, sin él salen rayas.
      sun.shadow.bias = -0.0002;
      sun.shadow.normalBias = reach * 2 / fine * 1.5;
      root.add(sun, sun.target);
    }

    // Los paneles de grip (F6.22.2): a su tamaño, del color de su tela, y
    // dan sombra (una tela tapa la luz directa; lo que deja pasar sale de
    // ella como fuente blanda, abajo).
    for (const g of sc.grip || []) {
      const tilted = (g.tiltDeg || 0) >= 1;
      const h = tilted ? Math.max(g.heightM || 1, 0.05) : Math.max((g.top || 2.5) - (g.bottom || 0), 0.05);
      const mat = new THREE.MeshStandardMaterial({ color: g.rgb, roughness: 0.9,
        transparent: g.opacity < 1, opacity: g.opacity, side: THREE.DoubleSide });
      const panel = new THREE.Mesh(new THREE.BoxGeometry(g.widthM || 1, h, 0.03), mat);
      panel.castShadow = true;
      panel.receiveShadow = true;
      const grp = new THREE.Group();
      panel.position.y = tilted ? (g.centreM || 1.5) : (g.bottom || 0) + h / 2;
      // Inclinado hacia su cara delantera, sobre su ancho (F6.22.1).
      if (tilted) panel.rotation.x = (g.tiltDeg || 0) * Math.PI / 180;
      grp.add(panel);
      grp.position.copy(V(g.at[0], g.at[1], g.z0 || 0));
      grp.rotation.y = -(g.yawDeg || 0) * Math.PI / 180;
      grp.name = (g.name || 'Grip') + ' · ' + g.id;
      grp.userData.id = g.id; grp.userData.movable = true; grp.userData.dragY = g.z0 || 0; grp.userData.rotatable = true; grp.userData.liftable = true;
      grp.userData.grip = true;
      picks.push(grp);
      root.add(grp);
    }
    // La luz que sale de telas y rebotes, la del fotómetro.
    let areas = 0;
    for (const s of clearView ? [] : sc.soft || []) {
      if (lit >= maxLights + 6) break;
      lit++;
      const col = lightColor(s, 5600);
      const p = V(s.pos[0] + s.dir[0] * 0.05, s.pos[1] + s.dir[1] * 0.05, s.pos[2] + s.dir[2] * 0.05);
      const half = clamp((s.beamDeg || 120) / 2, 20, 85) * Math.PI / 180;
      const sl = physical
        ? new THREE.SpotLight(col, (s.cd || 0) * k, 0, half, 1, 2)
        : new THREE.SpotLight(col, power(0.5), 0, half, 1, LEGACY_DECAY);
      sl.position.copy(p);
      sl.target.position.copy(p.clone().add(V(s.dir[0], s.dir[1], s.dir[2]).multiplyScalar(3)));
      root.add(sl, sl.target);
      // Una superficie mate (120° o más; un rebote plateado sigue como foco)
      // emite como Lambert, igual que en el fotómetro: luminancia = candelas
      // en el eje / área, así
      // que de frente da lo mismo que el fotómetro. El foco se queda en una
      // capa que no se dibuja porque el glTF no admite luces de área.
      const area = (s.widthM || 0) * (s.heightM || 0);
      if (physical && area > 0 && (s.beamDeg || 0) >= 120 && areas < MAX_AREA) {
        areas++;
        if (!areaReady) { THREE.RectAreaLightUniformsLib.init(); areaReady = true; }
        const rect = new THREE.RectAreaLight(col, (s.cd || 0) * k / area, s.widthM, s.heightM);
        rect.position.copy(p);
        rect.lookAt(sl.target.position);
        root.add(rect);
        sl.layers.set(31);
      }
    }

    // Las apagadas que cabrían guardan su sitio, para encenderlas sin esperar.
    // Con muchas encendidas no: cada una cuesta un poco en cada imagen.
    const spare = [];
    if (!clearView) {
      let shadows = maxShadows - shadowed.size;
      fixtures.forEach((f) => {
        if (f.on || chosen.size + spare.length >= Math.min(maxLights, 16)) return;
        const point = (f.beamDeg || 360) >= 180, ies = !point && Array.isArray(f.ies) && f.ies.length > 2;
        // La sombra y el perfil gastan una textura cada uno.
        const map = ies && shadows > 0, cast = shadows - (map ? 1 : 0) > 0 && !(point && cubes >= 3);
        shadows -= (map ? 1 : 0) + (cast ? 1 : 0);
        if (point && cast) cubes++;
        spare.push((point ? 'point' : 'spot') + (cast ? '+' : '') + (map ? '*' : ''));
      });
    }
    steadyLights(spare, JSON.stringify([fixtures.map((f) => f.id), (sc.grip || []).map((g) => g.id), (sc.walls || []).length, maxLights, clearView, bounce, ground()]));

    // Quién da sombra: todo menos los haces, el suelo, el cristal, el agua y
    // el propio cuerpo de los aparatos, que taparía su luz.
    if (!clearView) {
      const noCast = new Set([floor]);
      for (const g of [L.fixtures, L.glass]) if (g) g.traverse((o) => noCast.add(o));
      root.traverse((o) => {
        if (!o.isMesh || (o.material && o.material.blending === THREE.AdditiveBlending)) return;
        o.castShadow = !noCast.has(o) && !o.userData.water;
        o.receiveShadow = true;
      });
    }

    wetUniforms.irisWet.value.set(wetNow ? 1 : 0, wetNow && sc.environment.wet === 'puddles' ? 1 : 0, 0, 0);
    // Un material hecho para el otro suelo se rehace.
    const suit = (m) => { if (m && m.isMeshStandardMaterial && m !== gi.dots.material && (m.userData.ground || '') !== ground()) { m.userData.ground = ground(); if (m.version) m.needsUpdate = true; } };
    scene.traverse((o) => { if (o.material) [].concat(o.material).forEach(suit); });
    for (const m of looks) { [].concat(m.userData.looks.solid).forEach(suit); [].concat(m.userData.looks.seen).forEach(suit); }
    placeScans(sc.scans || []);
    wallsBox.makeEmpty();
    for (const m of looks) wallsBox.expandByObject(m);
    setBounce(sc, bounce, box, new THREE.Color(1, 1, 1).multiplyScalar((env === 'studio' ? 0 : Math.max(skyLux, 0.5) * 0.7 + 0.2) * k), skyLux * k);

    const first = radius === 20 && center.lengthSq() === 0;
    center = c;
    radius = Math.max(sz.x, sz.z, sz.y * 2, 6) * 0.75;
    orthoFrustum();
    if (first) setView('iso', true);
    // Mirando por una cámara: si la planta la ha movido, el visor la sigue
    // (salvo mientras se la está pilotando desde aquí).
    else if (camView && !look && !fly && !anim) {
      if ((sc.cameras || []).some((k) => k.id === camView.id)) viewFromCamera(camView.id);
      else leaveCamera();
    }
    if (keep) highlight(keep);
    post({ type: 'loaded', fixtures: fixtures.length, lit, on: litInfo.on });
    remeasure();
    wake();
    // Escenas seguidas (un mando que se arrastra) son movimiento.
    const t = performance.now();
    if (t - lastLoad < 500) lastMove = t;
    lastLoad = t;
  }

  // Los mapas de sombra se repintan solo si ha cambiado algo de lo que tapa o
  // de lo que alumbra: su sitio, su forma o si se ve.
  const hashF = new Float32Array(1), hashI = new Int32Array(hashF.buffer);
  let shadowHash = 0;
  function shadowsDirty() {
    let h = 17;
    const add = (v) => { hashF[0] = v; h = Math.imul(h ^ hashI[0], 16777619); };
    const lights = [];
    scene.traverseVisible((o) => {
      if (!o.castShadow) return;
      add(o.id);
      const e = o.matrixWorld.elements;
      for (let i = 0; i < 16; i++) add(e[i]);
      if (o.isLight) {
        lights.push(o);
        if (o.target) { const q = o.target.matrixWorld.elements; add(q[12]); add(q[13]); add(q[14]); }
      } else if (o.geometry) {
        add(o.geometry.id);
        const pos = o.geometry.attributes.position;
        if (pos) add(pos.version || 0);
      }
    });
    const dirty = h !== shadowHash;
    shadowHash = h;
    for (const l of lights) { l.shadow.autoUpdate = false; if (dirty) l.shadow.needsUpdate = true; }
  }
  // three.js rehace todos los materiales cuando cambia cuántas luces hay de
  // cada clase: segundos con el visor parado al apagar un foco. Su sitio lo
  // guarda una luz a cero, que no se calcula en ningún punto (G.9b).
  const idle = new THREE.Group(), idlePool = {}, idleMap = new THREE.DataTexture(new Uint8Array([0, 0, 0, 255]), 1, 1);
  idleMap.needsUpdate = true;
  scene.add(idle);
  let slots = {}, slotsKey = '';
  function steadyLights(spare, key) {
    const now = {}, add = (k) => { now[k] = (now[k] || 0) + 1; };
    root.traverse((o) => {
      if (!o.isLight || !(o.layers.mask & 1)) return;
      if (o.isPointLight || o.isSpotLight) add((o.isPointLight ? 'point' : 'spot') + (o.castShadow ? '+' : '') + (o.map ? '*' : ''));
      else if (o.isRectAreaLight) add('area');
    });
    const lit = { ...now };
    spare.forEach(add);
    // Lo que ya hubo en este mismo set, si caben sus texturas.
    const kinds = new Set([...Object.keys(now), ...Object.keys(slots)]), want = {};
    const maps = (c) => Object.entries(c).reduce((s, [k, n]) => s + n * ((k.includes('+') ? 1 : 0) + (k.includes('*') ? 1 : 0)), 0);
    for (const k of kinds) want[k] = Math.max(now[k] || 0, key === slotsKey ? slots[k] || 0 : 0);
    slots = maps(want) <= Math.max(maps(now), key === slotsKey ? maps(slots) : 0) ? want : now;
    slotsKey = key;
    idle.clear();
    for (const k of Object.keys(slots)) {
      const pool = idlePool[k] = idlePool[k] || [];
      for (let i = 0; i < slots[k] - (lit[k] || 0); i++) {
        if (!pool[i]) {
          const l = pool[i] = k === 'area' ? new THREE.RectAreaLight(0x000000, 0, 0.01, 0.01) : k.startsWith('point') ? new THREE.PointLight(0x000000, 0, 1) : new THREE.SpotLight(0x000000, 0, 1, 0.1);
          if (k.includes('*')) l.map = idleMap;
          if (k.includes('+')) {
            l.castShadow = true;
            l.shadow.mapSize.set(16, 16);
            l.shadow.camera.near = 0.01;
            l.shadow.camera.far = 0.02;
          }
          l.layers.enable(GI_LAYER);
          l.layers.enable(GI_LIT);
        }
        idle.add(pool[i]);
      }
    }
  }
  // Antes de cada imagen, también las fotos por pasadas (mueven las fuentes).
  scene.onBeforeRender = shadowsDirty;

  // Las luces reales que caben y las encendidas en la última carga.
  let litInfo = { lit: 0, on: 0 };

  // ¿Cuenta este foco para lo que ve la cámara por la que se mira? Alumbra
  // el sujeto (el punto de foco) o está dentro del campo. Sin VF, nada.
  function frameTest(sc) {
    const q = camView && (sc.cameras || []).find((k) => k.id === camView.id);
    if (!q) return () => false;
    const tilt = (q.tiltDeg || 0) * Math.PI / 180;
    const cz = (q.z0 || 0) + (q.z || 1.5);
    const cp = V(q.at[0], q.at[1], cz);
    const ahead = V(q.at[0] + q.dir[0] * Math.cos(tilt), q.at[1] + q.dir[1] * Math.cos(tilt), cz + Math.sin(tilt)).sub(cp).normalize();
    const subject = cp.clone().addScaledVector(ahead, Math.max(1, q.focusM || 3));
    const field = ((q.hfovDeg || 40) / 2 + 12) * Math.PI / 180;
    return (f) => {
      const p = V(f.pos[0], f.pos[1], f.pos[2]);
      const beam = V(f.aim[0], f.aim[1], f.aim[2]).sub(p).normalize();
      const toSubject = subject.clone().sub(p);
      const reach = (f.beamDeg || 360) >= 180 ? Math.PI : clamp(f.beamDeg / 2 + 15, 5, 90) * Math.PI / 180;
      const lights = toSubject.length() < 30 && toSubject.normalize().angleTo(beam) < reach;
      const seen = p.clone().sub(cp).normalize().angleTo(ahead) < field;
      return lights || seen;
    };
  }

  function setView(v, instant) {
    warm.hold = 0;
    if (typeof v === 'string' && v.startsWith('cam:')) {
      viewFromCamera(v.slice(4));
      // Si no caben todas las luces, se eligen otra vez para este encuadre.
      if (lastScene && litInfo.lit < litInfo.on) load(lastScene);
      return;
    }
    const wasCam = !!camView;
    leaveCamera();
    if (wasCam && lastScene && litInfo.lit < litInfo.on) load(lastScene);
    const R = radius * 1.25, c = center;
    let to;
    if (v === 'top') to = new THREE.Vector3(c.x, c.y + R * 1.3, c.z + 0.001);
    else if (v === 'front') to = new THREE.Vector3(c.x, c.y + R * 0.15, c.z + R);
    else if (v === 'back') to = new THREE.Vector3(c.x, c.y + R * 0.15, c.z - R);
    else if (v === 'right') to = new THREE.Vector3(c.x + R, c.y + R * 0.15, c.z);
    else if (v === 'left') to = new THREE.Vector3(c.x - R, c.y + R * 0.15, c.z);
    else to = new THREE.Vector3(c.x + R * 0.62, c.y + R * 0.6, c.z + R * 0.78);
    post({ type: 'view', view: v });
    const from = cam.position.clone(), fromT = controls.target.clone();
    if (instant) {
      cam.position.copy(to);
      controls.target.copy(c);
      camO.zoom = 1;
      camO.updateProjectionMatrix();
      controls.update();
      return;
    }
    const t0 = performance.now();
    anim = (now) => {
      const k = clamp((now - t0) / 550, 0, 1);
      const e = k < 0.5 ? 2 * k * k : 1 - Math.pow(-2 * k + 2, 2) / 2;
      cam.position.lerpVectors(from, to, e);
      controls.target.lerpVectors(fromT, c, e);
      if (k >= 1) anim = null;
    };
  }

  // ── Por la cámara ─────────────────────────────────────────────────────
  // La relación de aspecto de lo que graba: la del sensor (y el anamórfico),
  // o 16:9 si la cámara no dice su alto.
  function camAspect(q) {
    const w = q.sensorMm, h = q.sensorHeightMm;
    if (!w || !h) return 16 / 9;
    return clamp((w / h) * (q.squeeze || 1), 1, 3);
  }

  function aspectText(a) {
    for (const [v, t] of [[16 / 9, '16:9'], [1.85, '1.85'], [2.39, '2.39'], [1.5, '3:2'], [4 / 3, '4:3'], [2, '2:1'], [1.9, '1.90']]) {
      if (Math.abs(a - v) < 0.02) return t;
    }
    return a.toFixed(2);
  }

  // La propia cámara no se ve cuando se mira por ella.
  function hideOwnCamera(id) {
    for (const o of picks) if (o.userData.cam) o.visible = o.userData.id !== id;
  }

  // La animación de las marcas (UI.14): actores y cámaras en su pose de
  // cada momento, sin rehacer la escena. Mirando por una cámara que se
  // mueve, el VF va con ella.
  function setPoses(list) {
    for (const p of list || []) {
      const g = picks.find((o) => o.userData.id === p.id);
      if (!g) continue;
      if (g.userData.cam) {
        const q = lastScene && (lastScene.cameras || []).find((k) => k.id === p.id);
        if (!q) continue;
        const cz = (q.z0 || 0) + (q.z || 1.5);
        const tilt = (q.tiltDeg || 0) * Math.PI / 180;
        const pos = V(p.at[0], p.at[1], cz);
        const aim = V(p.at[0] + p.dir[0] * Math.cos(tilt), p.at[1] + p.dir[1] * Math.cos(tilt), cz + Math.sin(tilt));
        g.position.copy(pos);
        g.lookAt(aim);
        if (g.userData.legs) g.userData.legs.quaternion.copy(g.quaternion).invert();
        if (camView && camView.id === p.id && !look && !fly) {
          cam.position.copy(pos);
          controls.target.copy(V(p.at[0] + p.dir[0] * 5 * Math.cos(tilt), p.at[1] + p.dir[1] * 5 * Math.cos(tilt), cz + 5 * Math.sin(tilt)));
          controls.update();
        }
      } else {
        const at = V(p.at[0], p.at[1], g.position.y);
        g.position.x = at.x;
        g.position.z = at.z;
        const f = g.children[0];
        if (f && p.dir) f.rotation.y = Math.atan2(p.dir[0], -p.dir[1]);
      }
    }
  }

  function viewFromCamera(id) {
    const q = lastScene && (lastScene.cameras || []).find((k) => k.id === id);
    if (!q) return;
    setOrtho(false);
    const aspect = camAspect(q);
    const hfov = (q.hfovDeg || 40) * Math.PI / 180;
    camView = {
      id, aspect, z0: q.z0 || 0,
      lensMm: parseFloat(q.lens) || 0, tStop: q.tStop || 0, focusM: q.focusM || 0,
      sensorMm: q.sensorMm || 24.89,
      roll: (q.rollDeg || 0) * Math.PI / 180,
      label: q.name + (q.lens ? ' · ' + q.lens : '') + ' · ' + aspectText(aspect),
      data: q,
    };
    // El campo vertical que da ese horizontal en su formato: dentro del
    // marco se ve siempre lo mismo, sea cual sea el tamaño del panel.
    camView.vfovFrame = 2 * Math.atan(Math.tan(hfov / 2) / aspect);
    hideOwnCamera(id);
    const z = (q.z0 || 0) + (q.z || 1.5);
    const pos = V(q.at[0], q.at[1], z);
    cam.position.copy(pos);
    const tilt = (q.tiltDeg || 0) * Math.PI / 180;
    controls.target.copy(V(q.at[0] + q.dir[0] * 5 * Math.cos(tilt), q.at[1] + q.dir[1] * 5 * Math.cos(tilt), z + 5 * Math.sin(tilt)));
    controls.update();
    anim = null;
    placeFrame();
    post({ type: 'view', view: 'cam:' + id });
  }

  // Lo que ve la cámara `id`, en 16:9, como PNG en base64 dentro de un JSON (ED.5): para
  // dibujar el storyboard encima. Se pinta en el lienzo y se lee en el
  // mismo instante, sin los conos, la propia cámara ni los mandos.
  // Con calidad (ST.5), la foto es la media de muchas pasadas: cada una con
  // la imagen movida menos de un píxel (bordes limpios) y la fuente de cada
  // foco que da sombra movida dentro de su tamaño (sombras con penumbra de
  // verdad). Sin librerías nuevas; tarda un poco más.
  const STILL_PASSES = 16;
  function cameraStill(id, opts) {
    const quality = !!(opts && opts.quality);
    const q = lastScene && (lastScene.cameras || []).find((k) => k.id === id);
    if (!q) return null;
    const { w, h } = size();
    wake();
    dome.visible = domeOn;
    setOpaque(true);
    if (gi.on && (gi.busy || gi.mirror)) {
      renderer.render(scene, cam); // las sombras, al día antes de las sondas
      finishBounce();
    }
    // Siempre a resolución completa, aunque se pida a media reproducción.
    renderer.setPixelRatio(fullRatio);
    const pr = fullRatio;
    const aspect = camAspect(q);
    let bw = w, bh = w / aspect;
    if (bh > h) { bh = h; bw = h * aspect; }
    const x0 = (w - bw) / 2, y0 = (h - bh) / 2;
    const hfov = (q.hfovDeg || 40) * Math.PI / 180;
    const vfov = 2 * Math.atan(Math.tan(hfov / 2) / aspect) * 180 / Math.PI;
    const c = new THREE.PerspectiveCamera(vfov, aspect, 0.05, 4000);
    const z = (q.z0 || 0) + (q.z || 1.5);
    c.position.copy(V(q.at[0], q.at[1], z));
    const tilt = (q.tiltDeg || 0) * Math.PI / 180;
    c.lookAt(V(q.at[0] + q.dir[0] * 5 * Math.cos(tilt), q.at[1] + q.dir[1] * 5 * Math.cos(tilt), z + 5 * Math.sin(tilt)));
    if (q.rollDeg) c.rotateZ(-q.rollDeg * Math.PI / 180);
    const hide = [gizmo, selectedBox, aimHandle, vtx && vtx.group, placeGhost, labelsGroup, measureGroup, floorGrid, ...cones, ...picks.filter((o) => o.userData.id === id)]
      .filter((o) => o && o.visible);
    hide.forEach((o) => (o.visible = false));
    // Con su profundidad de campo, como se ve por el visor (ST.4).
    const coc = cocScaleOf(parseFloat(q.lens) || 0, q.tStop || 0, q.focusM || 0, q.sensorMm, bw * pr);
    const W = Math.round(bw * pr), H = Math.round(bh * pr);
    const out = document.createElement('canvas');
    out.width = W;
    out.height = H;
    const g = out.getContext('2d', { willReadFrequently: quality });
    let rt = null;
    if (coc > 0) {
      // Lo que mide el trozo de lienzo donde va: un píxel, un píxel.
      rt = new THREE.WebGLRenderTarget(Math.floor(bw * pr), Math.floor(bh * pr), { type: THREE.HalfFloatType, samples: 4 });
      rt.depthTexture = new THREE.DepthTexture(rt.width, rt.height);
    }
    function pass() {
      if (rt) {
        withContact(c, aoBox.set(0, 0, rt.width, rt.height), bw, bh, 'still', () => {
          renderer.setRenderTarget(rt);
          renderer.clear();
          renderer.render(scene, c);
          renderer.setRenderTarget(null);
        });
      }
      renderer.setViewport(x0, y0, bw, bh);
      renderer.setScissor(x0, y0, bw, bh);
      renderer.setScissorTest(true);
      renderer.clear();
      if (rt) fxDraw(rt, c, coc, q.focusM, false);
      else withContact(c, aoBox.set(x0 * pr, y0 * pr, bw * pr, bh * pr), bw, bh, 'still', () => renderer.render(scene, c));
      renderer.setScissorTest(false);
      g.drawImage(renderer.domElement, x0 * pr, y0 * pr, bw * pr, bh * pr, 0, 0, W, H);
    }
    wetMirror(c, W, H);
    if (!quality) {
      pass();
    } else {
      // Los focos que dan sombra, para mover su fuente en cada pasada.
      const soft = [];
      scene.traverse((o) => {
        if (o.isLight && o.castShadow) soft.push({ o, p: o.position.clone(), r: (o.userData.sizeM || 0.3) / 2 });
      });
      const sum = new Float32Array(W * H * 3);
      for (let k = 0; k < STILL_PASSES; k++) {
        // Una rejilla de Halton: pasadas bien repartidas, siempre iguales.
        const hx = halton(k + 1, 2) - 0.5, hy = halton(k + 1, 3) - 0.5;
        c.setViewOffset(W, H, hx, hy, W, H);
        for (const l of soft) {
          const a = 2 * Math.PI * halton(k + 1, 5), d = l.r * Math.sqrt(halton(k + 1, 7));
          l.o.position.set(l.p.x + Math.cos(a) * d, l.p.y + (halton(k + 1, 11) - 0.5) * l.r, l.p.z + Math.sin(a) * d);
        }
        pass();
        const px = g.getImageData(0, 0, W, H).data;
        for (let i = 0, j = 0; i < px.length; i += 4, j += 3) {
          sum[j] += px[i]; sum[j + 1] += px[i + 1]; sum[j + 2] += px[i + 2];
        }
      }
      c.clearViewOffset();
      for (const l of soft) l.o.position.copy(l.p);
      const img = g.createImageData(W, H);
      for (let i = 0, j = 0; i < img.data.length; i += 4, j += 3) {
        img.data[i] = sum[j] / STILL_PASSES;
        img.data[i + 1] = sum[j + 1] / STILL_PASSES;
        img.data[i + 2] = sum[j + 2] / STILL_PASSES;
        img.data[i + 3] = 255;
      }
      g.putImageData(img, 0, 0);
    }
    // El mismo viñeteado de la lente que en el VF.
    const circle = lensCircle(q, W, H);
    if (circle) {
      g.save();
      g.translate(W / 2, H / 2);
      g.scale(circle.rx / circle.ry, 1);
      const grad = g.createRadialGradient(0, 0, 0, 0, 0, circle.ry);
      for (const [at, a] of VIGNETTE_STOPS) grad.addColorStop(at, 'rgba(0,0,0,' + a + ')');
      g.fillStyle = grad;
      const sx = circle.ry / circle.rx;
      g.fillRect(-W / 2 * sx, -H / 2, W * sx, H);
      g.restore();
    }
    if (rt) dropImage(rt);
    hide.forEach((o) => (o.visible = true));
    return JSON.stringify({ png: out.toDataURL('image/png').split(',')[1], w: out.width, h: out.height });
  }

  function halton(i, b) {
    let f = 1, r = 0;
    while (i > 0) { f /= b; r += f * (i % b); i = Math.floor(i / b); }
    return r;
  }

  // La elipse del círculo de imagen en un marco de boxW × boxH píxeles
  // (con el squeeze, se estira a lo ancho). Nula si cubre o no se sabe.
  function lensCircle(q, boxW, boxH) {
    const ic = q && q.imageCircleMm, sw = q && q.sensorMm, sh = q && q.sensorHeightMm;
    if (!ic || !sw || !sh) return null;
    const s = q.squeeze || 1;
    const aspect = boxW / boxH;
    // Lo que se ve del sensor en vertical, en mm (el marco va recortado si
    // el formato se sale de 1:1–3:1).
    const hp = sw * s / sh >= aspect ? sh : sw * s / aspect;
    const k = boxH / hp;
    const rx = ic / 2 * k * s, ry = ic / 2 * k;
    const out = (boxW / 2 / rx) ** 2 + (boxH / 2 / ry) ** 2;
    if (out <= 1 / (0.98 * 0.98)) return null;
    // Portholing: el círculo ni llega al lado corto.
    return { rx, ry, porthole: rx < boxW / 2 && ry < boxH / 2 };
  }
  // El marco del sensor entero, con la misma escala que lensCircle: el
  // centro del modo es el del sensor.
  function sensorGate(q, boxW, boxH) {
    const full = q && q.sensorFull, sw = q && q.sensorMm, sh = q && q.sensorHeightMm;
    if (!full || !sw || !sh) return null;
    const s = q.squeeze || 1;
    const hp = sw * s / sh >= boxW / boxH ? sh : sw * s / (boxW / boxH);
    const k = boxH / hp;
    const gw = full[0] * k * s, gh = full[1] * k;
    if (gw <= boxW + 1 && gh <= boxH + 1) return null;
    return { w: Math.max(gw, boxW), h: Math.max(gh, boxH) };
  }
  function placeGate(q, boxW, boxH) {
    const g = sensorGate(q, boxW, boxH);
    if (!g) { gate.style.display = 'none'; return; }
    gate.style.display = 'block';
    gate.style.left = (boxW - g.w) / 2 - 2 + 'px';
    gate.style.top = (boxH - g.h) / 2 - 2 + 'px';
    gate.style.width = g.w + 'px';
    gate.style.height = g.h + 'px';
  }
  const VIGNETTE_STOPS = [[0.86, 0], [0.97, 0.6], [1, 1]];

  function placeFrame() {
    if (!camView) { frame.style.display = 'none'; return; }
    const { w, h } = size();
    // La banda de la marca de IRIS bajo el marco (UI.15), como el logo
    // bajo el monitor de una ARRI; en ventanas pequeñas, sin ella.
    const brandH = h >= 360 && w >= 360 ? Math.round(Math.max(28, Math.min(54, h * 0.075))) : 0;
    const availH = h - brandH;
    const boxH = Math.min(availH * 0.9, (w * 0.9) / camView.aspect);
    // El objetivo manda (UI.10): el campo de la ventana se rehace para que
    // la altura del marco sea exactamente la del fotograma. Antes solo se
    // calculaba al entrar y, al cambiar el panel, el marco mentía.
    camP.fov = 2 * Math.atan(Math.tan(camView.vfovFrame / 2) * h / Math.max(boxH, 1)) * 180 / Math.PI;
    // El eje de la cámara pasa por el centro del marco, que sube media
    // banda: la imagen se corre igual.
    if (brandH > 0) camP.setViewOffset(w, h, 0, brandH / 2, w, h);
    else camP.clearViewOffset();
    camP.updateProjectionMatrix();
    const boxW = boxH * camView.aspect;
    frame.style.display = 'block';
    frame.style.left = (w - boxW) / 2 + 'px';
    frame.style.top = (availH - boxH) / 2 + 'px';
    frame.style.width = boxW + 'px';
    frame.style.height = boxH + 'px';
    frameLabel.textContent = camView.label;
    coverage = lensCircle(camView.data, boxW, boxH);
    if (coverage) {
      const stops = VIGNETTE_STOPS.map(([at, a]) => 'rgba(0,0,0,' + a + ') ' + at * 100 + '%').join(',');
      vignette.style.background = 'radial-gradient(ellipse ' + coverage.rx + 'px ' + coverage.ry + 'px at 50% 50%,' + stops + ')';
      vignette.style.display = 'block';
    } else {
      vignette.style.display = 'none';
    }
    placeGate(camView.data, boxW, boxH);
    drawGuides(boxW, boxH);
    placeHud(boxW, (availH - boxH) / 2, brandH);
  }

  function leaveCamera() {
    if (!camView) return;
    camView = null;
    look = null;
    hideOwnCamera(null);
    camP.clearViewOffset();
    camP.fov = 45;
    camP.updateProjectionMatrix();
    placeFrame();
  }

  // ── Medir ─────────────────────────────────────────────────────────────
  function clearMeasure() {
    measurePts = [];
    if (measureGroup) {
      scene.remove(measureGroup);
      dispose(measureGroup);
      measureGroup = null;
    }
  }

  function measureAt(e) {
    const r = rayAt(e);
    const hit = r.intersectObjects(root.children, true).find((i) => i.object.isMesh && visible(i.object) && i.object.material && i.object.material.blending !== THREE.AdditiveBlending);
    const p = hit ? hit.point.clone() : onPlane(e, 0);
    if (!p) return;
    if (measurePts.length >= 2) clearMeasure();
    measurePts.push(p);
    if (!measureGroup) { measureGroup = new THREE.Group(); scene.add(measureGroup); }
    const dot = new THREE.Mesh(new THREE.SphereGeometry(0.08, 12, 8), new THREE.MeshBasicMaterial({ color: 0xe8963f }));
    dot.position.copy(p);
    measureGroup.add(dot);
    if (measurePts.length === 2) {
      const [a, b] = measurePts;
      measureGroup.add(new THREE.Line(new THREE.BufferGeometry().setFromPoints([a, b]), new THREE.LineBasicMaterial({ color: 0xe8963f })));
      const d = a.distanceTo(b);
      const dz = b.y - a.y;
      const dxy = Math.hypot(b.x - a.x, b.z - a.z);
      post({ type: 'measure', d, dz, dxy });
    }
  }

  // ── Luz en el suelo ───────────────────────────────────────────────────
  function setFloorLight(f) {
    if (floorLight) {
      scene.remove(floorLight);
      dispose(floorLight);
      floorLight = null;
    }
    if (!f) return;
    const img = new Image();
    img.onload = () => {
      const tx = new THREE.Texture(img);
      tx.needsUpdate = true;
      tx.colorSpace = THREE.SRGBColorSpace;
      const w = f.x1 - f.x0, h = f.yTop - f.yBottom;
      const m = new THREE.Mesh(new THREE.PlaneGeometry(w, h), new THREE.MeshBasicMaterial({ map: tx, transparent: true, blending: THREE.AdditiveBlending, depthWrite: false }));
      m.rotation.x = -Math.PI / 2;
      m.position.copy(V((f.x0 + f.x1) / 2, (f.yTop + f.yBottom) / 2, 0.02));
      if (floorLight) { scene.remove(floorLight); dispose(floorLight); }
      floorLight = m;
      scene.add(m);
    };
    img.src = 'data:image/png;base64,' + f.png;
  }

  // ── Escaneos ──────────────────────────────────────────────────────────
  function b64ToBuffer(b64) {
    const bin = atob(b64);
    const out = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out.buffer;
  }

  async function loadScan(file, format) {
    const bridge = window.flutter_inappwebview;
    if (!bridge) throw new Error('sin app');
    const b64 = await bridge.callHandler('iris', { type: 'scanData', file });
    if (!b64) throw new Error('El archivo del escaneo no está en esta máquina.');
    const buffer = b64ToBuffer(b64);
    if (format === 'obj') {
      return new THREE.OBJLoader().parse(new TextDecoder().decode(buffer));
    }
    if (format === 'ply') {
      const splat = splatPoints(buffer);
      if (splat) return splat;
      const geo = new THREE.PLYLoader().parse(buffer);
      geo.computeBoundingBox();
      // Sin caras (una nube de puntos o un splat): puntos con su color.
      if (!geo.index) {
        return new THREE.Points(geo, new THREE.PointsMaterial({ size: 0.02, vertexColors: !!geo.attributes.color }));
      }
      geo.computeVertexNormals();
      return new THREE.Mesh(geo, new THREE.MeshStandardMaterial({ vertexColors: !!geo.attributes.color, roughness: 0.9 }));
    }
    return await new Promise((resolve, reject) =>
      new THREE.GLTFLoader().parse(buffer, '', (g) => resolve(g.scene), reject));
  }

  // Un PLY de gaussian splats (Postshot, Scaniverse, Polycam…) como nube de
  // puntos con su color de verdad (F6.20 E5). El PLYLoader no conoce sus
  // campos: el color va en f_dc_* (armónicos de orden 0) y la opacidad sin
  // sigmoide. Es una capa visual: no recibe la luz de los focos. `null` si
  // no es un splat.
  function splatPoints(buffer) {
    const head = new TextDecoder().decode(new Uint8Array(buffer, 0, Math.min(buffer.byteLength, 16384)));
    const end = head.indexOf('end_header\n');
    if (end < 0 || !/format binary_little_endian/.test(head) || !/property float f_dc_0/.test(head)) return null;
    const sizes = { char: 1, uchar: 1, int8: 1, uint8: 1, short: 2, ushort: 2, int16: 2, uint16: 2,
      int: 4, uint: 4, int32: 4, uint32: 4, float: 4, float32: 4, double: 8, float64: 8 };
    let count = 0, inVertex = false, stride = 0;
    const props = {};
    for (const line of head.slice(0, end).split('\n')) {
      const w = line.trim().split(/\s+/);
      if (w[0] === 'element') {
        inVertex = w[1] === 'vertex';
        if (inVertex) count = parseInt(w[2], 10);
        else if (count) break;
      } else if (w[0] === 'property' && inVertex) {
        if (w[1] === 'list' || !(w[1] in sizes)) return null;
        props[w[2]] = { at: stride, type: w[1] };
        stride += sizes[w[1]];
      }
    }
    for (const k of ['x', 'y', 'z', 'f_dc_0', 'f_dc_1', 'f_dc_2']) {
      if (!props[k] || props[k].type.indexOf('float') !== 0) return null;
    }
    const view = new DataView(buffer, head.slice(0, end).length + 'end_header\n'.length);
    // Más de 2 millones de puntos no van fluidos en el iPad: se saltan.
    const step = Math.max(1, Math.ceil(count / 2000000));
    const pos = [], col = [];
    const SH0 = 0.28209479177387814;
    const f = (i, k) => view.getFloat32(i * stride + props[k].at, true);
    for (let i = 0; i < count; i += step) {
      if ((i + 1) * stride > view.byteLength) break;
      if (props.opacity && 1 / (1 + Math.exp(-f(i, 'opacity'))) < 0.2) continue;
      pos.push(f(i, 'x'), f(i, 'y'), f(i, 'z'));
      for (const k of ['f_dc_0', 'f_dc_1', 'f_dc_2']) {
        // El color del splat es sRGB; la escena trabaja en lineal.
        col.push(Math.pow(Math.min(1, Math.max(0, 0.5 + SH0 * f(i, k))), 2.2));
      }
    }
    const geo = new THREE.BufferGeometry();
    geo.setAttribute('position', new THREE.Float32BufferAttribute(pos, 3));
    geo.setAttribute('color', new THREE.Float32BufferAttribute(col, 3));
    geo.computeBoundingBox();
    const pts = new THREE.Points(geo, new THREE.PointsMaterial({ size: 0.015, vertexColors: true }));
    pts.userData.splat = true;
    return pts;
  }

  // El escaneo recibe la luz de los focos y da sombra.
  function shadowed(obj) {
    if (obj) {
      obj.traverse((o) => {
        if (!o.isMesh) return;
        o.castShadow = true;
        o.receiveShadow = true;
      });
    }
    return obj;
  }

  function placeScans(list) {
    const keep = new Set(list.map((q) => q.id));
    for (const id of Object.keys(scanWrappers)) {
      if (!keep.has(id)) { scansGroup.remove(scanWrappers[id]); delete scanWrappers[id]; }
    }
    for (const q of list) {
      let w = scanWrappers[q.id];
      if (!w) {
        w = new THREE.Group();
        w.userData.id = q.id;
        w.userData.movable = true;
        w.userData.rotatable = true;
        w.userData.liftable = true;
        w.userData.file = q.file;
        w.name = 'Escaneo · ' + q.id;
        scanWrappers[q.id] = w;
        scansGroup.add(w);
        if (!scanCache[q.file]) {
          scanCache[q.file] = loadScan(q.file, q.format).then(shadowed).catch((e) => {
            post({ type: 'scanError', id: q.id, message: String(e && e.message || e) });
            return null;
          });
        }
        scanCache[q.file].then((obj) => {
          if (obj && scanWrappers[q.id] === w) w.add(obj.clone());
        });
      }
      w.position.copy(V(q.at[0], q.at[1], q.z0 || 0));
      w.rotation.set(0, -(q.yawDeg || 0) * Math.PI / 180, 0);
      w.scale.setScalar(q.scale || 1);
      w.userData.dragY = q.z0 || 0;
      if (!picks.includes(w)) picks.push(w);
    }
  }

  function setOrtho(on) {
    const next = on ? camO : camP;
    if (next === cam) return;
    next.position.copy(cam.position);
    next.up.copy(cam.up);
    cam = next;
    controls.object = cam;
    camO.zoom = 1;
    orthoFrustum();
    controls.update();
  }

  // La fluidez. Mientras algo se mueve se mide lo que tarda cada imagen; si
  // no llega, primero se baja la resolución (`sharp`) y solo si ni así pasa
  // de 25 fps se quitan luces. En cuanto todo se para, se pinta otra vez a
  // resolución completa, y se repinta menos: así descansa la GPU, que además
  // comparten los otros visores.
  const fullRatio = renderer.getPixelRatio();
  const MIN_SHARP = Math.max(0.5, Math.min(1, 0.9 / fullRatio));
  const REST_MS = 250, REST_EVERY = 150;
  let sharp = 1;
  // La resolución con la que ya fue lento: al subir no se vuelve a ella.
  let slowSharp = 0;
  // El tope de luces con el que ya fue lento.
  let slowAt = 0;
  let paces = [], lastMove = 0, lastTick = 0, lastDraw = 0, lastLoad = 0, skip = 0, wasMoving = false, rigBusy = false;
  const seenCam = new THREE.Matrix4(), seenProj = new THREE.Matrix4();
  // Sin pintar (el visor secundario mientras no está a la vista).
  let paused = false;
  // Algo ha cambiado: que se pinte ya.
  const wake = () => { lastDraw = 0; };
  let pressed = 0;
  addEventListener('pointerdown', () => { pressed++; }, true);
  for (const e of ['pointerup', 'pointercancel']) addEventListener(e, () => { pressed = Math.max(0, pressed - 1); }, true);
  addEventListener('blur', () => { pressed = 0; });
  for (const e of ['wheel', 'keydown', 'resize']) addEventListener(e, wake, { capture: true, passive: true });

  // Empieza a medir de cero: los primeros cuadros compilan o reservan memoria.
  function remeasure() { paces = []; skip = 6; }

  // Si se está moviendo algo que se ve.
  function inMotion(now, dt) {
    cam.updateMatrixWorld();
    const moved = !seenCam.equals(cam.matrixWorld) || !seenProj.equals(cam.projectionMatrix);
    seenCam.copy(cam.matrixWorld);
    seenProj.copy(cam.projectionMatrix);
    // Un parón del equipo a mitad de un movimiento no es estar quieto.
    if (dt > 100 && wasMoving) lastMove = Math.max(lastMove, now - 100);
    if (moved || play || fly || anim || rigBusy || pressed) lastMove = now;
    return (wasMoving = now - lastMove < REST_MS);
  }

  function watchFrames(dt) {
    // Un salto grande es una recarga o una pausa, no el ritmo del visor.
    if (document.hidden || dt > 400) return;
    if (skip > 0) { skip--; return; }
    paces.push(dt);
    if (paces.length < 15) return;
    const pace = paces.slice().sort((a, b) => a - b)[7];
    if (pace > 26 && sharp > MIN_SHARP) {
      // El tiempo va con los píxeles: se salta de una vez a la que toca.
      slowSharp = sharp;
      sharp = Math.max(MIN_SHARP, Math.floor(sharp * Math.sqrt(20 / pace) * 20) / 20);
      remeasure();
    } else if (pace > 40 && lightBudget > MIN_LIGHTS && litInfo.lit > MIN_LIGHTS) {
      slowAt = lightBudget;
      lightBudget = Math.max(MIN_LIGHTS, Math.ceil(Math.min(lightBudget, litInfo.lit) * 0.66));
      if (lastScene) load(lastScene);
    } else if (pace < 22 && paces.length >= 90) {
      // Va holgado: primero vuelven las luces y después la nitidez.
      const up = Math.min(lightCap, Math.ceil(lightBudget * 1.5), slowAt ? slowAt - 1 : lightCap);
      if (litInfo.lit < litInfo.on && up > lightBudget) {
        lightBudget = up;
        if (lastScene) load(lastScene);
      } else {
        const next = Math.min(1, sharp + 0.1);
        if (sharp < 1 && (!slowSharp || next < slowSharp - 0.01)) sharp = next;
        remeasure();
      }
    } else if (paces.length >= 90) paces = paces.slice(-15);
  }

  // ── El cielo (N.2) ───────────────────────────────────────────────────────
  // Un cielo calculado que se ve y además ilumina. El reparto de brillo es el
  // de los cielos tipo CIE; el color, el sol bajo y las nubes van encima. Se
  // pinta una vez en un mapa de 360° y se escala para que dé, sobre un suelo
  // despejado, los mismos lux de cielo que usa el fotómetro.
  const SKY_KINDS = {
    //          a     b      c   d     e    nubes suave gris
    clear:    [-1, -0.32, 10, -3, 0.45, 0.12, 0, 0],
    partly:   [-1, -0.32, 10, -3, 0.45, 0.4, 0, 0],
    hazy:     [-1, -0.15, 10, -3, 0.45, 0.3, 1, 0.55],
    overcast: [4, -0.7, 0, -1, 0, 1, 1, 1],
    storm:    [4, -0.7, 0, -1, 0, 1.25, 0.35, 1],
    moon:     [-1, -0.32, 4, -3, 0.3, 0.25, 1, 0.1],
    city:     [1, -0.6, 0, -1, 0, 1, 1, 0.7],
    dark:     [-1, -0.32, 0, -1, 0, 0.1, 1, 0.1],
  };
  const SKY_W = 2048, SKY_H = 1024;
  const SKY_DIR = `
    vec3 skyDir(vec2 uv) {
      float el = (uv.y - 0.5) * 3.14159265, az = (uv.x - 0.5) * 6.2831853;
      return vec3(cos(el) * cos(az), sin(el), cos(el) * sin(az));
    }
    vec2 skyUv(vec3 d) {
      return vec2(atan(d.z, d.x) / 6.2831853 + 0.5, asin(clamp(d.y, -1.0, 1.0)) / 3.14159265 + 0.5);
    }`;
  const FULL_QUAD = 'varying vec2 vUv; void main(){ vUv = uv; gl_Position = vec4(position.xy, 0.0, 1.0); }';
  const skyMaker = { scene: new THREE.Scene(), cam: new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 1), rt: null, small: null, key: '' };
  skyMaker.mat = new THREE.ShaderMaterial({
    uniforms: {
      cie: { value: [0, 0, 0, 0, 0] }, sun: { value: new THREE.Vector3(0, 1, 0) }, cover: { value: 0 }, soft: { value: 0 }, grey: { value: 0 },
      night: { value: 0 }, sunToSky: { value: 0 }, sunColor: { value: new THREE.Vector3(1, 1, 1) }, glow: { value: 0 },
    },
    vertexShader: FULL_QUAD,
    fragmentShader: SKY_DIR + `
      varying vec2 vUv;
      uniform float cie[5]; uniform vec3 sun, sunColor;
      uniform float cover, soft, grey, night, sunToSky, glow;
      float hash(vec3 p) { p = fract(p * vec3(0.1031, 0.1030, 0.0973)); p += dot(p, p.yxz + 33.33); return fract((p.x + p.y) * p.z); }
      float noise(vec3 p) {
        vec3 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
        return mix(mix(mix(hash(i), hash(i + vec3(1,0,0)), f.x), mix(hash(i + vec3(0,1,0)), hash(i + vec3(1,1,0)), f.x), f.y),
                   mix(mix(hash(i + vec3(0,0,1)), hash(i + vec3(1,0,1)), f.x), mix(hash(i + vec3(0,1,1)), hash(i + vec3(1,1,1)), f.x), f.y), f.z);
      }
      float fbm(vec3 p) { float s = 0.0, a = 0.5; for (int i = 0; i < 6; i++) { s += a * noise(p); p = p * 2.03 + 17.1; a *= 0.5; } return s; }
      float phi(float c) { return 1.0 + cie[0] * exp(cie[1] / max(c, 0.02)); }
      float ind(float x) { return 1.0 + cie[2] * (exp(cie[3] * x) - exp(cie[3] * 1.5708)) + cie[4] * cos(x) * cos(x); }
      float lum(vec3 c) { return dot(c, vec3(0.2126, 0.7152, 0.0722)); }
      float density(vec3 q) {
        float big = fbm(q * 0.55), small = fbm(q * 1.9 + 5.0);
        return big * 0.72 + small * 0.28;
      }
      void main() {
        vec3 d = skyDir(vUv);
        float up = max(d.y, 0.0), toSun = acos(clamp(dot(d, sun), -1.0, 1.0));
        float level = phi(up) * ind(toSun) / (phi(1.0) * ind(acos(clamp(sun.y, -1.0, 1.0))));
        level = max(level, 0.02);
        // Azul arriba, pálido en el horizonte; con el sol bajo, cálido hacia él
        // y rosado enfrente.
        float low = 1.0 - smoothstep(0.03, 0.42, sun.y);
        float hor = exp(-up * 4.5);
        vec3 col = mix(vec3(0.16, 0.36, 0.92), vec3(0.55, 0.74, 1.0), hor);
        float side = dot(normalize(vec3(d.x, 0.0, d.z) + 1e-5), normalize(vec3(sun.x, 0.0, sun.z) + 1e-5)) * 0.5 + 0.5;
        vec3 warm = mix(vec3(0.82, 0.58, 0.72), vec3(1.0, 0.52, 0.2), pow(max(side, 0.0), 1.5));
        col = mix(col, warm, low * (1.0 - night) * exp(-up * 3.2) * 0.9);
        col = mix(col, vec3(0.9, 0.97, 1.05), grey);
        col /= max(lum(col), 1e-3);
        vec3 L = col * level;
        // Nubes en una capa, vistas en perspectiva hacia el horizonte.
        if (cover > 0.0 && d.y > 0.0) {
          vec3 q = vec3(d.xz / (d.y + 0.12) * 1.15, 3.7);
          float n = density(q), thr = mix(0.72, 0.3, min(cover, 1.0));
          float edge = mix(0.09, 0.3, soft);
          float a = smoothstep(thr, thr + edge, n);
          // El lado del sol, más claro: lo que hay de nube hacia él.
          float toward = density(q + vec3(normalize(sun.xz + 1e-4) * 0.16, 0.0));
          float shade = clamp(0.62 + (n - toward) * 3.2, 0.25, 1.15) * mix(1.0, 0.72, smoothstep(thr, thr + 0.4, n));
          vec3 lit = sunColor * sunToSky * shade * 1.15 + vec3(0.86, 0.94, 1.06) * mix(0.75, 1.0, shade);
          if (cover > 0.99) lit = vec3(0.92, 0.98, 1.06) * level * mix(0.55, 1.35, 1.0 - smoothstep(0.3, 0.75, n)) * (cover > 1.1 ? 1.0 - 0.45 * smoothstep(0.35, 0.7, n) : 1.0);
          a *= smoothstep(0.0, 0.1, d.y);
          L = mix(L, lit, a * mix(1.0, 0.75, night));
        }
        // El resplandor de la ciudad, pegado al horizonte.
        L += vec3(1.0, 0.6, 0.32) * glow * exp(-up * 5.0);
        // Por debajo del horizonte manda el suelo: ahí no alumbra el cielo.
        L *= smoothstep(-0.02, 0.0, d.y);
        gl_FragColor = vec4(min(L, vec3(400.0)), 1.0);
      }`,
    depthTest: false, depthWrite: false, toneMapped: false,
  });
  skyMaker.copy = new THREE.ShaderMaterial({
    uniforms: { map: { value: null } }, vertexShader: FULL_QUAD,
    fragmentShader: 'varying vec2 vUv; uniform sampler2D map; void main(){ vec3 s = vec3(0.0); for (int i = 0; i < 8; i++) for (int j = 0; j < 8; j++) s += texture2D(map, vUv + (vec2(float(i), float(j)) + 0.5 - 4.0) / 8.0 / vec2(64.0, 32.0)).rgb; gl_FragColor = vec4(s / 64.0, 1.0); }',
    depthTest: false, depthWrite: false, toneMapped: false,
  });
  skyMaker.quad = new THREE.Mesh(new THREE.PlaneGeometry(2, 2), skyMaker.mat);
  skyMaker.scene.add(skyMaker.quad);

  // El cielo puesto: una esfera alrededor de la cámara que se pinta primero.
  const dome = new THREE.Mesh(new THREE.SphereGeometry(1, 48, 24), new THREE.ShaderMaterial({
    uniforms: {
      map: { value: null }, gain: { value: 1 }, sun: { value: new THREE.Vector3(0, 1, 0) }, disc: { value: new THREE.Vector3() },
      low: { value: new THREE.Vector3() }, high: { value: new THREE.Vector3() }, haze: { value: new THREE.Vector3() }, ...airUniforms, fogColor2: { value: new THREE.Vector3() }, fogMix: { value: 0 }, seen: { value: 1 },
    },
    vertexShader: 'varying vec3 vDir; void main(){ vDir = position; vec4 p = projectionMatrix * vec4(mat3(viewMatrix) * position, 1.0); gl_Position = p.xyww; }',
    fragmentShader: SKY_DIR + AIR + `
      varying vec3 vDir;
      uniform sampler2D map; uniform vec3 sun, disc, low, high, haze, fogColor2; uniform float gain, fogMix, seen;
      void main() {
        vec3 d = normalize(vDir);
        vec3 c = textureLod(map, skyUv(d), 0.0).rgb * gain;
        // Solo para verlo, no alumbra: de noche una cámara lo vería casi negro.
        if (seen > 0.5) {
          c += mix(high, low, exp(-max(d.y, 0.0) * 5.0));
          float a = acos(clamp(dot(d, sun), -1.0, 1.0));
          c += disc * (smoothstep(0.0056, 0.0044, a) + 0.004 * exp(-a * 22.0) + 0.0006 * exp(-a * 5.0)) * step(0.0, d.y);
          // A ras de suelo, el color del aire: el del suelo lejano. Así no hay
          // raya donde acaba el suelo.
          c = mix(haze * irisAir(d.xz), c, smoothstep(0.0, 0.07, d.y));
        }
        c = mix(c, fogColor2, fogMix * exp(-max(d.y, 0.0) * 3.0));
        gl_FragColor = vec4(min(c, vec3(6.0e4)), 1.0);
        #include <tonemapping_fragment>
        #include <colorspace_fragment>
      }`,
    side: THREE.BackSide, depthWrite: false, depthTest: false, fog: false,
  }));
  dome.frustumCulled = false;
  dome.renderOrder = -1000;
  dome.visible = false;
  dome.raycast = () => {};
  scene.add(dome);

  function quadPass(mat, rt) {
    const old = renderer.getRenderTarget();
    skyMaker.quad.material = mat;
    renderer.setRenderTarget(rt);
    renderer.render(skyMaker.scene, skyMaker.cam);
    renderer.setRenderTarget(old);
  }

  // Qué cielo toca: el que manda la app o, si es de una versión anterior, el
  // que se deduce del sol.
  function skyOf(sc) {
    if (sc.sky) return sc.sky;
    const day = !!sc.sun;
    return { day, kind: day ? 'clear' : 'moon', lux: day ? sc.sun.skyLux || (sc.sun.lux || 0) * 0.25 : 0.25 };
  }

  // Pone el cielo de la escena. Devuelve el color del horizonte, para la
  // bruma, en la misma escala que la luz.
  function setSky(sc, k) {
    const sky = skyOf(sc), day = !!sky.day;
    const def = SKY_KINDS[sky.kind] || SKY_KINDS.clear;
    const at = sc.sun ? V(sc.sun.dir[0], sc.sun.dir[1], sc.sun.dir[2]).normalize() : V(0.4, 0.5, 0.6).normalize();
    const sunCol = sc.sun ? cctColor(sc.sun.cct || 5400) : new THREE.Color(1, 1, 1);
    const key = JSON.stringify([sky.kind, day, at.toArray().map((v) => v.toFixed(3)), sc.sun ? sc.sun.lux : 0, sky.lux]);
    if (!skyMaker.rt) {
      const o = { type: THREE.HalfFloatType, depthBuffer: false, wrapS: THREE.RepeatWrapping, minFilter: THREE.LinearFilter };
      skyMaker.rt = new THREE.WebGLRenderTarget(SKY_W, SKY_H, o);
      skyMaker.small = new THREE.WebGLRenderTarget(64, 32, o);
    }
    if (key !== skyMaker.key) {
      const u = skyMaker.mat.uniforms;
      u.cie.value = def.slice(0, 5);
      u.sun.value.copy(at);
      u.cover.value = def[5]; u.soft.value = def[6]; u.grey.value = def[7];
      u.night.value = day ? 0 : 1;
      u.glow.value = sky.kind === 'city' ? 1.6 : day ? 0 : 0.25;
      u.sunToSky.value = sc.sun ? Math.min(6, (sc.sun.lux || 0) * at.y / Math.max(sky.lux || 1, 1)) : 0;
      u.sunColor.value.set(sunCol.r, sunCol.g, sunCol.b);
      quadPass(skyMaker.mat, skyMaker.rt);
      skyMaker.copy.uniforms.map.value = skyMaker.rt.texture;
      quadPass(skyMaker.copy, skyMaker.small);
      const px = new Uint16Array(64 * 32 * 4);
      renderer.readRenderTargetPixels(skyMaker.small, 0, 0, 64, 32, px);
      const h = THREE.DataUtils.fromHalfFloat;
      let e = 0;
      const rim = [];
      for (let y = 16; y < 32; y++) {
        const a = (y + 0.5 - 16) / 32 * Math.PI;
        for (let x = 0; x < 64; x++) {
          const i = (y * 64 + x) * 4, r = h(px[i]), g = h(px[i + 1]), b = h(px[i + 2]);
          e += (0.2126 * r + 0.7152 * g + 0.0722 * b) * Math.sin(a) * Math.cos(a) * (Math.PI / 32) * (2 * Math.PI / 64);
          if (y === 16) rim.push([r, g, b]);
        }
      }
      skyMaker.lux = e;
      skyMaker.rim = rim;
      skyMaker.key = key;
    }
    const gain = skyMaker.lux > 0 ? (sky.lux || 0) * k / skyMaker.lux : 0;
    const u = dome.material.uniforms;
    u.map.value = skyMaker.rt.texture;
    u.gain.value = gain;
    u.sun.value.copy(at);
    // El sol en cuadro: su brillo es tan alto que siempre quema.
    const s = sc.sun ? (sc.sun.lux || 0) * k / 6.8e-5 : 0;
    u.disc.value.set(sunCol.r, sunCol.g, sunCol.b).multiplyScalar(Math.min(s, 5e4));
    const city = sky.kind === 'city';
    u.low.value.set(...(day ? [0, 0, 0] : city ? [0.05, 0.034, 0.022] : sky.kind === 'dark' ? [0.012, 0.012, 0.016] : [0.026, 0.026, 0.034]));
    u.high.value.set(...(day ? [0, 0, 0] : city ? [0.014, 0.012, 0.014] : sky.kind === 'dark' ? [0.002, 0.003, 0.007] : [0.006, 0.01, 0.024]));
    // El color del aire en el horizonte, con todo lo que ahí se ve del cielo:
    // también el resplandor del sol y, de noche, lo que no alumbra. De la
    // vuelta entera salen los dos colores, hacia el sol y en contra, que
    // mejor la cuentan.
    const low = u.low.value.toArray(), disc = u.disc.value.toArray(), flat = Math.hypot(at.x, at.z);
    const ax = flat > 1e-3 ? at.x / flat : 1, az = flat > 1e-3 ? at.z / flat : 0;
    const mean = [0, 0, 0], wc = [0, 0, 0];
    let m = 0, mm = 0;
    skyMaker.rim.forEach((c, x) => {
      const t = ((x + 0.5) / 64 - 0.5) * 2 * Math.PI, side = Math.cos(t) * ax + Math.sin(t) * az;
      const w = Math.pow(Math.max(0.5 + 0.5 * side, 0), 3), a = Math.acos(Math.max(-1, Math.min(1, side * flat)));
      const halo = 0.0006 * Math.exp(-a * 5);
      m += w / 64; mm += w * w / 64;
      for (let i = 0; i < 3; i++) {
        const v = c[i] * gain + low[i] + disc[i] * halo;
        mean[i] += v / 64; wc[i] += w * v / 64;
      }
    });
    const slope = mean.map((v, i) => (wc[i] - m * v) / Math.max(mm - m * m, 1e-6));
    const away = mean.map((v, i) => Math.max(0, v - slope[i] * m));
    const share = (c) => c.map((v, i) => v / Math.max(mean[i], 1e-9));
    airUniforms.irisAirAway.value.set(...share(away));
    airUniforms.irisAirSun.value.set(...share(away.map((v, i) => Math.max(0, v + slope[i]))));
    airUniforms.irisAirAt.value.set(ax, az);
    skyMaker.horizon = mean;
    u.haze.value.set(...mean);
    return new THREE.Color(u.haze.value.x, u.haze.value.y, u.haze.value.z);
  }

  // ── El rebote de la luz (G.6) ────────────────────────────────────────────
  // Una rejilla de sondas por sala, y otra fuera. Cada sonda mira en todas direcciones,
  // guarda la luz que le llega (armónicos esféricos de orden 2) y three.js la
  // reparte por las superficies. La primera pasada recoge lo que devuelven
  // paredes y suelo con luz directa, y el cielo que se ve desde ahí; las
  // siguientes suman un rebote más. Se calcula a ratos, sin parar el visor.
  // Lo lento es mirar, así que se hace una vez (R.4): de cada punto que ve una
  // sonda se guarda a qué distancia está, hacia dónde mira y de qué color es.
  // Al cambiar una luz solo se iluminan esos puntos, todos de una vez.
  const GI_LAYER = 5, GI_LIT = 7, GI_FACE = 12, GI_COLS = 12, GI_RAYS = 6 * GI_FACE * GI_FACE, GI_PASSES = 3;
  const GI_MAX = navigator.maxTouchPoints > 1 ? 220 : 900;
  // Fuera de la rejilla (lo alto de una fachada, el suelo hasta el horizonte)
  // la sonda del borde se apaga en unos metros y queda la luz del cielo, que
  // va en el hueco que sobra en la textura. En una sala con techo, no.
  const GI_INSIDE = 'return all( greaterThanEqual( samplePos, probesMin - margin ) ) && all( lessThanEqual( samplePos, probesMax + margin ) );';
  // Cada superficie lee un paso por delante de sí: a medio, una pared cogía
  // luz de las sondas del otro lado.
  const GI_AHEAD = 'vec3 samplePos = worldPos + worldNormal * probeSpacing * 0.5;';
  const GI_RESULT = 'return max( result, vec3( 0.0 ) );';
  // Cada sala lee solo sus sondas (R.3): si no, la luz pasa por las paredes.
  // Van todas en la misma textura, una detrás de otra; en cuál cae un punto lo
  // dice su contorno. Lo que no está en ninguna usa la rejilla de fuera.
  const GI_GRID = 'vec3 gridRange = probesMax - probesMin;', GI_RES = 'vec3 res = probesResolution;';
  const GI_LOW = '( samplePos - probesMin ) / gridRange', GI_DEPTH = 'float atlasDepth  = 7.0 * paddedSlices;', GI_BASE = 'float uvZBase     = uvw.z * nz + 1.0;';
  const GI_ROOMS = renderer.capabilities.maxFragmentUniforms >= 1024 ? 12 : 4, GI_EDGES = GI_ROOMS * 8, GI_DOORS = GI_ROOMS;
  const vec4s = (n) => ({ value: Array.from({ length: n }, () => new THREE.Vector4()) });
  Object.assign(giUniforms, {
    irisRooms: { value: 0 }, irisOutside: { value: 1 }, irisRoomLow: vec4s(GI_ROOMS), irisRoomHigh: vec4s(GI_ROOMS), irisRoomRes: vec4s(GI_ROOMS), irisRoomEdges: vec4s(GI_ROOMS), irisEdges: vec4s(GI_EDGES),
    irisDoors: { value: 0 }, irisDoorAt: vec4s(GI_DOORS), irisDoorTo: vec4s(GI_DOORS),
  });
  // Lo que guarda una sonda: 1, la superficie; 2, lo que brilla por sí mismo
  // (y la bruma que hay delante). Antes de calcular ninguna luz.
  giUniforms.irisLook = { value: 0 };
  THREE.ShaderChunk.clipping_planes_pars_fragment += '\nuniform int irisLook;';
  THREE.ShaderChunk.opaque_fragment = 'if ( irisLook == 1 ) { gl_FragColor = vec4( 0.0 ); return; }\n' + THREE.ShaderChunk.opaque_fragment;
  THREE.ShaderChunk.emissivemap_fragment += `
if ( irisLook > 0 ) {
	#ifndef OPAQUE
		discard;
	#endif
	float clear = 1.0;
	vec3 haze = vec3( 0.0 );
	#ifdef USE_FOG
		#ifdef FOG_EXP2
			clear = exp( - fogDensity * fogDensity * vFogDepth * vFogDepth );
		#else
			clear = 1.0 - smoothstep( fogNear, fogFar, vFogDepth );
		#endif
		haze = fogColor;
	#endif
	if ( irisLook == 2 ) { gl_FragColor = vec4( mix( haze, totalEmissiveRadiance, clear ), 1.0 ); return; }
	vec3 n = normalize( ( vec4( normal, 0.0 ) * viewMatrix ).xyz );
	n /= abs( n.x ) + abs( n.y ) + abs( n.z );
	vec2 o = n.y >= 0.0 ? n.xz : ( 1.0 - abs( n.zx ) ) * vec2( n.x < 0.0 ? - 1.0 : 1.0, n.z < 0.0 ? - 1.0 : 1.0 );
	o = floor( clamp( o * 0.5 + 0.5, 0.0, 1.0 ) * 4095.0 + 0.5 );
	vec3 c = floor( sqrt( clamp( diffuseColor.rgb, 0.0, 1.0 ) ) * 255.0 + 0.5 );
	gl_FragColor = vec4( length( vViewPosition ), o.x * 4096.0 + o.y, ( c.r * 256.0 + c.g ) * 256.0 + c.b, max( clear, 0.0001 ) );
	return;
}`;
  const giChunk = THREE.ShaderChunk.lightprobes_pars_fragment || '';
  const giReady = [GI_INSIDE, GI_RESULT, GI_AHEAD, GI_GRID, GI_RES, GI_LOW, GI_DEPTH, GI_BASE].every((s) => giChunk.includes(s)) && !!renderer.getContext().getExtension('EXT_color_buffer_float');
  if (giReady) {
    const at = 'vec3 getLightProbeGridIrradiance(';
    THREE.ShaderChunk.lightprobes_pars_fragment = giChunk.replace(GI_INSIDE, 'return true;').replace(at, `uniform int irisRooms;
uniform float irisOutside;
uniform vec4 irisRoomLow[ ${GI_ROOMS} ]; // esquina baja; dónde empieza en la textura
uniform vec4 irisRoomHigh[ ${GI_ROOMS} ]; // esquina alta; techo
uniform vec4 irisRoomRes[ ${GI_ROOMS} ]; // sondas por lado; 1 si no entra el cielo
uniform vec4 irisRoomEdges[ ${GI_ROOMS} ]; // primer lado del contorno, cuántos, suelo
uniform vec4 irisEdges[ ${GI_EDGES} ];
uniform int irisDoors;
uniform vec4 irisDoorAt[ ${GI_DOORS} ]; // un hueco entre dos salas, de lado a lado
uniform vec4 irisDoorTo[ ${GI_DOORS} ]; // qué salas; de qué altura a cuál
int irisRoomAt( vec3 p, vec3 n ) {
	vec2 q = p.xz + n.xz * 0.02;
	float h = p.y + n.y * 0.1;
	for ( int i = 0; i < irisRooms; i ++ ) {
		vec4 lo = irisRoomLow[ i ], hi = irisRoomHigh[ i ], e = irisRoomEdges[ i ];
		if ( h > hi.w || h < e.z - 0.1 ) continue;
		bool inside = false;
		int end = int( e.x + e.y );
		for ( int j = int( e.x ); j < end; j ++ ) {
			vec4 s = irisEdges[ j ];
			if ( ( s.y > q.y ) != ( s.w > q.y ) && q.x < ( s.z - s.x ) * ( q.y - s.y ) / ( s.w - s.y ) + s.x ) inside = ! inside;
		}
		if ( inside ) return i;
	}
	return - 1;
}
vec3 irisRoomLight( int room, ` + at.slice(at.indexOf('(') + 1)).replace(GI_RES, `vec3 low = probesMin, high = probesMax, res = probesResolution;
	float first = 0.0, closed = 0.0;
	if ( room >= 0 ) {
		low = irisRoomLow[ room ].xyz; high = irisRoomHigh[ room ].xyz; res = irisRoomRes[ room ].xyz;
		first = irisRoomLow[ room ].w; closed = irisRoomRes[ room ].w;
	}`).replace(GI_GRID, 'vec3 gridRange = high - low;').replace(GI_LOW, '( samplePos - low ) / gridRange')
      .replace(GI_DEPTH, 'vec3 atlas = vec3( textureSize( probesSH, 0 ) );\n\tfloat atlasDepth = atlas.z;')
      .replace(GI_BASE, 'float uvZBase = uvw.z * nz + 1.0 + first;\n\tuvw.xy *= res.xy / atlas.xy;')
      .replace(GI_AHEAD, 'vec3 samplePos = worldPos + worldNormal * probeSpacing;').replace(GI_RESULT, `vec3 past = max( max( low - worldPos, worldPos - high ), vec3( 0.0 ) );
	vec3 open = s6.w * vec3( 0.84, 0.99, 1.4 ) * ( 0.55 + 0.45 * y );
	float mine = closed > 0.5 ? 1.0 : room < 0 && irisOutside < 0.5 ? 0.0 : exp( - length( past ) / 2.5 );
	return mix( open, max( result, vec3( 0.0 ) ), mine );`);
    // En una puerta abierta las dos salas se funden: el suelo no cambia de
    // golpe en el umbral.
    const end = THREE.ShaderChunk.lightprobes_pars_fragment.lastIndexOf('#endif');
    THREE.ShaderChunk.lightprobes_pars_fragment = THREE.ShaderChunk.lightprobes_pars_fragment.slice(0, end) + `${at} highp sampler3D probesSH, vec3 probesMin, vec3 probesMax, vec3 probesResolution, vec3 worldPos, vec3 worldNormal ) {
	int room = irisRoomAt( worldPos, worldNormal ), other = - 1;
	float share = 0.0;
	if ( room >= 0 ) for ( int i = 0; i < irisDoors; i ++ ) {
		vec4 a = irisDoorAt[ i ], b = irisDoorTo[ i ];
		int to = int( b.x ) == room ? int( b.y ) : int( b.y ) == room ? int( b.x ) : - 1;
		if ( to < 0 || worldPos.y < b.z - 0.1 || worldPos.y > b.w + 0.1 ) continue;
		vec2 along = a.zw - a.xy, d = worldPos.xz - a.xy;
		float len = length( along ), t = dot( d, along ) / len;
		vec2 gap = vec2( 4.0 * max( 0.0, max( - t, t - len ) ), abs( d.x * along.y - d.y * along.x ) / len );
		// La pared del propio hueco mira a su sala: no recibe de la otra.
		float w = 0.5 * smoothstep( 1.0, 0.0, length( gap ) ) * ( 1.0 - abs( worldNormal.x * along.y - worldNormal.z * along.x ) / len );
		if ( w > share ) { share = w; other = to; }
	}
	vec3 light = irisRoomLight( room, probesSH, probesMin, probesMax, probesResolution, worldPos, worldNormal );
	if ( other >= 0 ) light = mix( light, irisRoomLight( other, probesSH, probesMin, probesMax, probesResolution, worldPos, worldNormal ), share );
	return light;
}
#endif`;
  }
  const gi = { on: false, key: '', busy: false, waiting: false, again: false, mirror: false, pass: 0, seen: 0, glowed: 0, job: 0, turn: 0, live: [], grids: [] };
  gi.light = Object.assign(new THREE.Light(0xffffff, 1), {
    isLightProbeGrid: true, priority: 0, texture: null, boundingBox: new THREE.Box3(), resolution: new THREE.Vector3(1, 1, 1),
  });
  gi.light.layers.enable(GI_LAYER);
  gi.light.layers.enable(GI_LIT);
  gi.light.visible = false;
  scene.add(gi.light);
  gi.cam = new THREE.PerspectiveCamera(90, 1, 0.03, 1500);
  gi.cam.layers.set(GI_LAYER);
  // Las seis caras: hacia dónde miran y su arriba. Y, por píxel, la base de
  // armónicos por su ángulo sólido.
  const GI_FACES = [[1, 0, 0, 0, 1, 0], [-1, 0, 0, 0, 1, 0], [0, 1, 0, 0, 0, 1], [0, -1, 0, 0, 0, -1], [0, 0, 1, 0, 1, 0], [0, 0, -1, 0, 1, 0]].map((f) => {
    const c = new THREE.PerspectiveCamera();
    c.up.set(f[3], f[4], f[5]);
    c.lookAt(f[0], f[1], f[2]);
    c.updateMatrixWorld();
    return { q: c.quaternion.clone(), m: c.matrixWorld.clone() };
  });
  const giBasis = new Float32Array(6 * GI_FACE * GI_FACE * 9);
  {
    let sum = 0;
    const d = new THREE.Vector3(), w = [];
    GI_FACES.forEach((f) => {
      for (let y = 0; y < GI_FACE; y++) for (let x = 0; x < GI_FACE; x++) {
        const u = (x + 0.5) / GI_FACE * 2 - 1, v = (y + 0.5) / GI_FACE * 2 - 1;
        const a = Math.pow(1 + u * u + v * v, -1.5);
        sum += a;
        d.set(u, v, -1).transformDirection(f.m);
        w.push([a, d.x, d.y, d.z]);
      }
    });
    w.forEach(([a, x, y, z], i) => {
      const s = a * 4 * Math.PI / sum;
      giBasis.set([0.282095, 0.488603 * y, 0.488603 * z, 0.488603 * x, 1.092548 * x * y, 1.092548 * y * z, 0.315392 * (3 * z * z - 1), 1.092548 * x * z, 0.546274 * (x * x - y * y)].map((b) => b * s), i * 9);
    });
  }

  // Los puntos guardados, para iluminarlos: uno por píxel, colocado donde está
  // en el set para la luz y las sombras, y pintado en su casilla. Mates: el
  // brillo depende de desde dónde se mira y aquí no se mira.
  const giTable = (() => {
    const d = new Float32Array(GI_RAYS * 4 * 4), v = new THREE.Vector3();
    for (let i = 0; i < GI_RAYS; i++) {
      const f = GI_FACES[Math.floor(i / (GI_FACE * GI_FACE))], x = i % GI_FACE, y = Math.floor(i / GI_FACE) % GI_FACE;
      v.set((x + 0.5) / GI_FACE * 2 - 1, (y + 0.5) / GI_FACE * 2 - 1, -1).transformDirection(f.m);
      d.set([v.x, v.y, v.z, 0], i * 4);
      for (let c = 0; c < 9; c++) d[(GI_RAYS * (1 + Math.floor(c / 3)) + i) * 4 + c % 3] = giBasis[i * 9 + c];
    }
    const t = new THREE.DataTexture(d, GI_RAYS, 4, THREE.RGBAFormat, THREE.FloatType);
    t.needsUpdate = true;
    return t;
  })();
  const giSheets = { irisSeen: { value: null }, irisGlow: { value: null }, irisTable: { value: giTable }, irisSpots: { value: null }, irisSheet: { value: new THREE.Vector2(1, 1) }, irisGain: { value: 1 } };
  gi.dots = new THREE.Points(new THREE.BufferGeometry(), new THREE.MeshStandardMaterial({ roughness: 1, metalness: 0, fog: false }));
  gi.dots.material.onBeforeCompile = (shader) => {
    Object.assign(shader.uniforms, aoUniforms, airUniforms, giUniforms, giSheets);
    shader.vertexShader = shader.vertexShader.replace('void main() {', `uniform highp sampler2D irisSeen, irisGlow, irisTable, irisSpots;
uniform vec2 irisSheet;
uniform float irisGain;
flat varying vec3 vIrisTint, vIrisShine, vIrisUp;
void main() {
	int probe = gl_VertexID / ${GI_RAYS}, ray = gl_VertexID % ${GI_RAYS};
	ivec2 cell = ivec2( ( probe % ${GI_COLS} ) * ${GI_FACE * 6} + ( ray / ${GI_FACE * GI_FACE} ) * ${GI_FACE} + ray % ${GI_FACE}, ( probe / ${GI_COLS} ) * ${GI_FACE} + ( ray / ${GI_FACE} ) % ${GI_FACE} );
	vec4 seen = texelFetch( irisSeen, cell, 0 );
	vec3 irisAt = texelFetch( irisSpots, ivec2( probe, 0 ), 0 ).xyz + texelFetch( irisTable, ivec2( ray, 0 ), 0 ).xyz * seen.x;
	vec2 o = vec2( floor( seen.y / 4096.0 ), mod( seen.y, 4096.0 ) ) / 4095.0 * 2.0 - 1.0;
	vec3 irisUp = vec3( o.x, 1.0 - abs( o.x ) - abs( o.y ), o.y );
	if ( irisUp.y < 0.0 ) irisUp.xz = ( 1.0 - abs( irisUp.zx ) ) * vec2( irisUp.x < 0.0 ? - 1.0 : 1.0, irisUp.z < 0.0 ? - 1.0 : 1.0 );
	irisUp = seen.w > 0.0 ? normalize( irisUp ) : vec3( 0.0, 1.0, 0.0 );
	vIrisUp = irisUp;
	vec3 tint = vec3( floor( seen.z / 65536.0 ), mod( floor( seen.z / 256.0 ), 256.0 ), mod( seen.z, 256.0 ) ) / 255.0;
	vIrisTint = tint * tint * seen.w;
	vIrisShine = texelFetch( irisGlow, cell, 0 ).rgb * irisGain;`)
      .replace('#include <beginnormal_vertex>', 'vec3 objectNormal = irisUp;').replace('#include <begin_vertex>', 'vec3 transformed = irisAt;')
      .replace('#include <fog_vertex>', '#include <fog_vertex>\n\tgl_Position = vec4( ( vec2( cell ) + 0.5 ) / irisSheet * 2.0 - 1.0, 0.0, 1.0 );\n\tgl_PointSize = 1.0;');
    shader.fragmentShader = shader.fragmentShader.replace('void main() {', 'flat varying vec3 vIrisTint, vIrisShine, vIrisUp;\nvoid main() {')
      .replace('#include <normal_fragment_begin>', 'vec3 normal = normalize( ( viewMatrix * vec4( vIrisUp, 0.0 ) ).xyz ), nonPerturbedNormal = normal;')
      .replace('#include <color_fragment>', 'diffuseColor.rgb = vIrisTint;\n\ttotalEmissiveRadiance = vIrisShine;')
      .replace('#include <lights_physical_fragment>', '#include <lights_physical_fragment>\n\tmaterial.specularColor = vec3( 0.0 );\n\tmaterial.specularColorBlended = vec3( 0.0 );\n\tmaterial.specularF90 = 0.0;\n\tmaterial.roughness = 1.0;');
  };
  Object.assign(gi.dots, { frustumCulled: false, receiveShadow: true, visible: false, raycast: () => {} });
  gi.dots.layers.set(GI_LIT);
  scene.add(gi.dots);
  // Y lo que suma cada sonda: sus nueve coeficientes, en una fila.
  gi.sum = new THREE.Mesh(new THREE.PlaneGeometry(2, 2), new THREE.RawShaderMaterial({
    glslVersion: THREE.GLSL3, depthTest: false, depthWrite: false, uniforms: { lit: { value: null }, irisTable: giSheets.irisTable },
    vertexShader: 'in vec3 position; void main() { gl_Position = vec4( position.xy, 0.0, 1.0 ); }',
    fragmentShader: `precision highp float; precision highp int; uniform highp sampler2D lit, irisTable; out vec4 color;
      void main() {
        int c = int( gl_FragCoord.x ), probe = int( gl_FragCoord.y );
        ivec2 at = ivec2( ( probe % ${GI_COLS} ) * ${GI_FACE * 6}, ( probe / ${GI_COLS} ) * ${GI_FACE} );
        vec3 s = vec3( 0.0 );
        for ( int i = 0; i < ${GI_RAYS}; i ++ ) s += texelFetch( irisTable, ivec2( i, 1 + c / 3 ), 0 )[ c % 3 ] * texelFetch( lit, at + ivec2( ( i / ${GI_FACE * GI_FACE} ) * ${GI_FACE} + i % ${GI_FACE}, ( i / ${GI_FACE} ) % ${GI_FACE} ), 0 ).rgb;
        color = vec4( s, 1.0 );
      }`,
  }));
  gi.sum.frustumCulled = false;
  gi.sum.layers.set(GI_LIT);
  gi.sumScene = new THREE.Scene();
  gi.sumScene.add(gi.sum);

  function giTexture(x, y, depth) {
    const t = new THREE.Data3DTexture(new Uint16Array(x * y * depth * 4), x, y, depth);
    t.format = THREE.RGBAFormat;
    t.type = THREE.HalfFloatType;
    t.minFilter = t.magFilter = THREE.LinearFilter;
    t.unpackAlignment = 1;
    t.needsUpdate = true;
    return t;
  }
  const giOne = new THREE.Vector3(1, 1, 1), giBlack = { texture: giTexture(1, 1, 21), res: giOne, box: new THREE.Box3(giOne.clone().negate(), giOne), outside: 1, rooms: [] };
  gi.maxDepth = renderer.getContext().getParameter(renderer.getContext().MAX_3D_TEXTURE_SIZE);
  // Mientras llega la primera pasada: una luz pareja, como la de antes.
  function giFlat(c) {
    const t = giTexture(1, 1, 21), h = THREE.DataUtils.toHalfFloat;
    for (let s = 0; s < 3; s++) t.image.data.set([h(c.r / 0.886227), h(c.g / 0.886227), h(c.b / 0.886227), 0], s * 4);
    return t;
  }

  // Prepara el rebote de la escena recién cargada. [box]: lo que ocupa.
  function setBounce(sc, on, box, ambient, sky) {
    gi.on = on;
    gi.sky = sky;
    gi.light.visible = on;
    giMetals(false);
    gi.metals = new Set();
    if (!on) { gi.busy = gi.waiting = gi.again = gi.mirror = false; gi.job++; gi.key = gi.look = ''; scene.environment = null; return; }
    if (!gi.env) mirrorSet(true);
    if (mirrorReady) {
      scene.environment = gi.env.texture;
      const note = (m) => { if (m && m.userData && m.userData.metal > 0.35 && 'metalness' in m) gi.metals.add(m); };
      root.traverse((o) => { if (o.isMesh) [].concat(o.material).forEach(note); });
      for (const m of looks) { note(m.userData.looks.solid); note(m.userData.looks.seen); }
      giMetals(scene.environmentIntensity > 0);
    }
    // Qué ven las sondas: el decorado y el cielo. Los aparatos no (su luz ya
    // cuenta aparte), ni las personas, ni telas y rebotes, que tienen la suya.
    const skip = new Set();
    for (const g of [L.fixtures, L.people, L.glass]) if (g) g.traverse((o) => skip.add(o));
    for (const o of picks) if (o.userData.cam || o.userData.grip) o.traverse((x) => skip.add(x));
    root.traverse((o) => {
      if (o.isLight) { if (o.layers.mask === 1) { o.layers.enable(GI_LAYER); o.layers.enable(GI_LIT); } return; }
      if (o.isMesh && o.receiveShadow && !skip.has(o)) o.layers.enable(GI_LAYER);
    });
    scansGroup.traverse((o) => { if (o.isMesh) o.layers.enable(GI_LAYER); });
    dome.layers.enable(GI_LAYER);
    // Lo que se ve desde las sondas y lo que brilla solo (cielo, bruma).
    const look = JSON.stringify([sc.walls, sc.ceilings, sc.rooms, sc.surfaces, sc.solids, sc.halls, sc.materials, sc.stairs, sc.sweeps, sc.terrains, sc.drapes, sc.props, sc.pillars, sc.environment, (sc.scans || []).length]);
    const glow = JSON.stringify([sc.sun, sc.sky, sc.fog]);
    const scale = (sc.exposure && sc.exposure.scale) || 1;
    const key = JSON.stringify([look, glow, scale, sc.fixtures, sc.soft, sc.grip, lightBudget]);
    if (key === gi.key) return;
    gi.key = key;
    gi.scale = scale;
    // Donde se rueda: alrededor de lo que hay puesto, con margen.
    const points = [];
    for (const f of sc.fixtures || []) points.push([f.pos[0], f.pos[1], f.pos[2]]);
    for (const p of [...(sc.people || []), ...(sc.cameras || [])]) points.push([p.at[0], p.at[1], (p.z0 || 0) + 1.7]);
    const around = new THREE.Box3();
    for (const p of points) around.expandByPoint(V(...p));
    if (around.isEmpty()) around.copy(box);
    const fit = (margin) => {
      const b = around.clone().expandByScalar(margin).intersect(box.clone().expandByScalar(0.5));
      if (b.isEmpty()) b.copy(box);
      b.min.y = Math.min(0, Math.max(b.min.y, -3)) + 0.02;
      b.max.y = Math.max(b.max.y, b.min.y + 2.5);
      return b;
    };
    // Mover un foco no cambia la rejilla, que lleva margen: habría que volver
    // a mirar. Solo si se sale, o si le sobra mucho sitio.
    const roomy = (b) => { const v = b.getSize(new THREE.Vector3()); return v.x * v.y * v.z; };
    const keep = gi.look === look && gi.around && gi.around.containsBox(fit(2.5)) && roomy(gi.around) < roomy(fit(4.5)) * 2;
    around.copy(keep ? gi.around : fit(4.5));
    gi.around = around;
    // Las salas: primero donde se rueda y luego las mayores, hasta que quepan.
    let edges = 0;
    const area = (o) => Math.abs(o.reduce((s, p, i) => { const q = o[(i + 1) % o.length]; return s + p[0] * q[1] - q[0] * p[1]; }, 0)) / 2;
    const rooms = (sc.rooms || sc.ceilings || []).map((c) => {
      const b = new THREE.Box3(), floor = c.floor || 0;
      for (const p of c.outline) b.expandByPoint(V(p[0], p[1], 0));
      b.min.x += 0.07; b.min.z += 0.07; b.max.x -= 0.07; b.max.z -= 0.07;
      b.min.y = floor + 0.02;
      b.max.y = c.z - 0.02;
      const closed = c.roofed !== false;
      // A cielo abierto y muy grande, solo la parte donde se rueda.
      if (!closed && b.intersectsBox(around)) b.intersect(around);
      const used = points.filter((p) => p[2] < c.z && inOutline(c.outline, p[0], p[1])).length;
      return { box: b, outline: c.outline, floor, top: c.z, closed, used, area: area(c.outline) };
    }).filter((c) => !c.box.isEmpty() && c.area > 0.5).sort((a, b) => (b.used > 0) - (a.used > 0) || b.area - a.area);
    rooms.forEach((c, i) => { c.fits = i < GI_ROOMS && edges + c.outline.length <= GI_EDGES; if (c.fits) edges += c.outline.length; });
    const over = rooms.some((c) => !c.fits);
    // Una sala dentro de otra manda sobre la grande.
    gi.rooms = rooms.filter((c) => c.fits).sort((a, b) => a.area - b.area);
    const apart = points.some((p) => !gi.rooms.some((c) => p[2] < c.top && inOutline(c.outline, p[0], p[1])));
    gi.places = gi.rooms.slice();
    // Los huecos abiertos entre dos salas.
    gi.doors = [];
    const side = (x, y, z) => gi.rooms.find((c) => z < c.top && z >= c.floor && inOutline(c.outline, x, y));
    for (const w of sc.walls || []) for (const o of w.openings || []) {
      // Un hueco sin marco solo dice a qué distancia está por la pared.
      const spot = (d) => {
        let i = 1, left = d;
        for (; i < w.points.length - 1; i++) { const l = Math.hypot(w.points[i][0] - w.points[i - 1][0], w.points[i][1] - w.points[i - 1][1]); if (left <= l) break; left -= l; }
        const [a, b] = [w.points[i - 1], w.points[i]], f = left / (Math.hypot(b[0] - a[0], b[1] - a[1]) || 1);
        return [a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f];
      };
      const [ax, ay, bx, by] = o.span || [...spot(o.from), ...spot(o.to)], len = Math.hypot(bx - ax, by - ay);
      if (!(len > 0.2)) continue;
      const nx = (by - ay) / len, ny = (ax - bx) / len, away = (w.thick || 0.1) / 2 + 0.1, off = (x, y) => Math.abs((x - ax) * nx + (y - ay) * ny);
      const shut = (o.leaves || []).reduce((s, l) => s + (off(l[0], l[1]) < 0.15 && off(l[2], l[3]) < 0.15 ? Math.hypot(l[2] - l[0], l[3] - l[1]) : 0), 0);
      if (shut > len * 0.6) continue;
      const mx = (ax + bx) / 2, my = (ay + by) / 2, low = (w.z0 || 0) + (o.sill || 0), high = (w.z0 || 0) + (o.head || 2.1);
      const one = side(mx + nx * away, my + ny * away, (low + high) / 2), two = side(mx - nx * away, my - ny * away, (low + high) / 2);
      if (one && two && one !== two) gi.doors.push({ at: [ax, -ay, bx, -by], one, two, low, high });
    }
    gi.doors = gi.doors.slice(0, GI_DOORS);
    if (!gi.rooms.length || over || apart) gi.places.unshift({ box: around, out: true, used: 1 });
    // Los reflejos, desde la primera cámara: ahí seguro que no hay un muro.
    const eye = (sc.cameras || [])[0] || (sc.people || [])[0];
    if (eye) gi.eye = V(eye.at[0], eye.at[1], (eye.z0 || 0) + (eye.z || 1.6));
    else gi.eye = gi.places[0].box.getCenter(new THREE.Vector3());
    if (!gi.lit) giUse(gi.lit = { texture: giFlat(ambient), res: giOne, box: gi.places[0].box, outside: 1, rooms: [] });
    const spots = JSON.stringify(gi.places.map((g) => [g.box, g.outline, g.used > 0]));
    if (gi.look !== look || gi.spots !== spots) {
      gi.look = look;
      gi.spots = spots;
      gi.glow = glow;
      restartBounce();
      return;
    }
    // La rejilla sirve: las salas ya colocadas siguen siendo las mismas.
    if (gi.glow !== glow) { gi.glow = glow; gi.glowed = 0; }
    if (gi.busy && gi.seen >= gi.live.length) gi.again = true;
    else if (!gi.busy) { gi.busy = true; gi.pass = 0; }
  }

  // Sin reflejos un metal se ve negro: con ellos va el suyo de verdad, y para
  // las sondas, que no los ven, el rebajado de siempre.
  function giMetals(real) {
    for (const m of gi.metals || []) m.metalness = real ? m.userData.metal : Math.min(m.userData.metal, 0.35);
  }

  // La vista de 360° para los reflejos, desde donde se rueda.
  function mirrorSet(blank) {
    if (!mirrorReady) return;
    if (!gi.cube) {
      gi.cube = new THREE.WebGLCubeRenderTarget(256, { type: THREE.HalfFloatType });
      gi.cubeCam = new THREE.CubeCamera(0.05, 1500, gi.cube);
      gi.cubeCam.layers.set(GI_LAYER);
      gi.pmrem = new THREE.PMREMGenerator(renderer);
    }
    const old = { rt: renderer.getRenderTarget(), before: scene.onBeforeRender, opaque: opaqueWalls, shadows: renderer.shadowMap.autoUpdate };
    dryMirror();
    scene.environmentIntensity = 0;
    if (!blank) {
      setOpaque(true);
      giMetals(false);
      scene.onBeforeRender = () => {};
      renderer.shadowMap.autoUpdate = false;
      dome.material.uniforms.seen.value = 0;
      gi.cubeCam.position.copy(gi.eye);
      gi.cubeCam.updateMatrixWorld();
      try {
        gi.cubeCam.update(renderer, scene);
      } finally {
        dome.material.uniforms.seen.value = 1;
        renderer.shadowMap.autoUpdate = old.shadows;
        scene.onBeforeRender = old.before;
        setOpaque(old.opaque);
      }
    }
    // Siempre en la misma textura: cambiarla rehace los materiales.
    gi.env = gi.pmrem.fromCubemap(gi.cube.texture, gi.env || null);
    renderer.setRenderTarget(old.rt);
    scene.environment = gi.env.texture;
    if (!blank) { giMetals(true); scene.environmentIntensity = 1; }
  }

  function inOutline(o, x, y) {
    let inside = false;
    for (let i = 0, j = o.length - 1; i < o.length; j = i++) {
      if ((o[i][1] > y) !== (o[j][1] > y) && x < (o[j][0] - o[i][0]) * (y - o[i][1]) / (o[j][1] - o[i][1]) + o[i][0]) inside = !inside;
    }
    return inside;
  }

  function giPlace(g, n, v) {
    const { res, box } = g, s = (a, c) => box.min[a] + (c + 0.5) * (box.max[a] - box.min[a]) / res[a];
    return v.set(s('x', n % res.x), s('y', Math.floor(n / res.x) % res.y), s('z', Math.floor(n / (res.x * res.y))));
  }

  function restartBounce() {
    if (!gi.on) return;
    const v = new THREE.Vector3(), sizes = gi.places.map((g) => g.box.getSize(new THREE.Vector3()));
    const roomAt = () => gi.rooms.find((c) => v.y < c.top && v.y > c.floor && inOutline(c.outline, v.x, -v.z));
    let step = Math.max(0.5, Math.cbrt(sizes.reduce((s, b) => s + b.x * b.y * b.z, 0) / GI_MAX) * 0.8);
    for (let turn = 0; turn < 90; turn++, step *= 1.05) {
      gi.grids = [];
      gi.live = [];
      let depth = 0;
      gi.places.forEach((p, i) => {
        // Donde no se rueda, sondas más separadas.
        const each = p.used ? step : Math.max(1, step * 1.6);
        const res = new THREE.Vector3(...['x', 'y', 'z'].map((a) => Math.max(2, Math.round(sizes[i][a] / each))));
        const g = { ...p, res, first: depth, data: null, known: null };
        depth += 7 * (res.z + 2);
        // Solo cuentan las sondas de su sala: las demás toman la luz de esas.
        g.known = Array.from({ length: res.x * res.y * res.z }, (_, n) => { giPlace(g, n, v); return p.out ? !roomAt() : roomAt() === p; });
        if (!g.known.includes(true)) g.known.fill(true);
        g.known.forEach((ok, n) => { if (ok) gi.live.push([g, n]); });
        gi.grids.push(g);
      });
      gi.depth = depth;
      if (gi.live.length <= GI_MAX && depth <= gi.maxDepth) break;
    }
    for (const g of gi.grids) g.data = new Float32Array(g.known.length * 27);
    // Dónde está cada sonda y las hojas donde apunta lo que ve.
    const count = gi.live.length, high = Math.ceil(count / GI_COLS) * GI_FACE, wide = GI_COLS * 6 * GI_FACE;
    const spots = new Float32Array(count * 4);
    gi.live.forEach(([g, n], i) => { giPlace(g, n, v); spots.set([v.x, v.y, v.z, 1], i * 4); });
    if (giSheets.irisSpots.value) giSheets.irisSpots.value.dispose();
    giSheets.irisSpots.value = new THREE.DataTexture(spots, count, 1, THREE.RGBAFormat, THREE.FloatType);
    giSheets.irisSpots.value.needsUpdate = true;
    if (!gi.sheets || gi.sheets[0].height !== high) {
      for (const t of gi.sheets || []) t.dispose();
      const near = { magFilter: THREE.NearestFilter, minFilter: THREE.NearestFilter };
      gi.sheets = [THREE.FloatType, THREE.HalfFloatType, THREE.HalfFloatType].map((type, i) => new THREE.WebGLRenderTarget(wide, high, { type, depthBuffer: i < 2, ...near }));
      giSheets.irisSeen.value = gi.sheets[0].texture;
      giSheets.irisGlow.value = gi.sheets[1].texture;
      gi.sum.material.uniforms.lit.value = gi.sheets[2].texture;
      giSheets.irisSheet.value.set(wide, high);
    }
    if (!gi.sums || gi.sums.height !== count) {
      if (gi.sums) gi.sums.dispose();
      gi.sums = new THREE.WebGLRenderTarget(9, count, { type: THREE.FloatType, depthBuffer: false, magFilter: THREE.NearestFilter, minFilter: THREE.NearestFilter });
    }
    gi.dots.geometry.setDrawRange(0, count * GI_RAYS);
    gi.pass = gi.seen = gi.glowed = 0;
    gi.again = false;
    gi.job++;
    gi.busy = true;
    gi.waiting = false;
  }

  // Lo que leen los materiales: la textura y dónde está cada sala en ella.
  function giUse(u) {
    gi.light.texture = u.texture;
    gi.light.resolution.copy(u.res);
    gi.light.boundingBox.copy(u.box);
    giUniforms.irisOutside.value = u.outside;
    giUniforms.irisRooms.value = u.rooms.length;
    giUniforms.irisDoors.value = (u.doors || []).length;
    (u.doors || []).forEach((d, i) => {
      giUniforms.irisDoorAt.value[i].set(...d.at);
      giUniforms.irisDoorTo.value[i].set(d.rooms[0], d.rooms[1], d.low, d.high);
    });
    let edge = 0;
    u.rooms.forEach((g, i) => {
      const { min, max } = g.box, o = g.outline;
      giUniforms.irisRoomLow.value[i].set(min.x, min.y, min.z, g.first);
      giUniforms.irisRoomHigh.value[i].set(max.x, max.y, max.z, g.top);
      giUniforms.irisRoomRes.value[i].set(g.res.x, g.res.y, g.res.z, g.closed ? 1 : 0);
      giUniforms.irisRoomEdges.value[i].set(edge, o.length, g.floor, 0);
      o.forEach((p, j) => { const q = o[(j + 1) % o.length]; giUniforms.irisEdges.value[edge++].set(p[0], -p[1], q[0], -q[1]); });
    });
  }

  const giLooked = () => gi.seen >= gi.live.length && gi.glowed >= gi.live.length;

  // Prepara la escena para las sondas, hace [work] y la deja como estaba.
  function giAside(work) {
    const old = { rt: renderer.getRenderTarget(), before: scene.onBeforeRender, auto: scene.matrixWorldAutoUpdate, opaque: opaqueWalls, gloss: scene.environmentIntensity, back: scene.background, color: renderer.getClearColor(new THREE.Color()), alpha: renderer.getClearAlpha(), dome: dome.visible, box: aoUniforms.irisAoBox.value.clone() };
    scene.environmentIntensity = 0;
    aoUniforms.irisAoBox.value.set(0, 0, 0, 0);
    setOpaque(true);
    scene.onBeforeRender = () => {};
    scene.matrixWorldAutoUpdate = false;
    dome.material.uniforms.seen.value = 0;
    try {
      work(old);
    } finally {
      giUniforms.irisLook.value = 0;
      dome.material.uniforms.seen.value = 1;
      dome.visible = old.dome;
      scene.background = old.back;
      renderer.setClearColor(old.color, old.alpha);
      scene.onBeforeRender = old.before;
      scene.matrixWorldAutoUpdate = old.auto;
      aoUniforms.irisAoBox.value.copy(old.box);
      scene.environmentIntensity = old.gloss;
      setOpaque(old.opaque);
      renderer.setRenderTarget(old.rt);
    }
  }

  // Apunta lo que ven las sondas que faltan, durante [ms] como mucho.
  function giSee(ms) {
    const end = performance.now() + ms, total = gi.live.length;
    if (gi.glowed === 0) giSheets.irisGain.at = gi.scale;
    giAside((old) => {
      while (!giLooked() && performance.now() < end) {
        // Primero las superficies y después lo que brilla: menos cambios.
        const glow = gi.seen >= total, from = glow ? gi.glowed : gi.seen, to = Math.min(total, from + 8), rt = gi.sheets[glow ? 1 : 0];
        giUniforms.irisLook.value = glow ? 2 : 1;
        dome.visible = glow && old.dome;
        scene.background = glow ? old.back : null;
        renderer.setClearColor(0x000000, 0);
        rt.scissorTest = true;
        for (let i = from; i < to; i++) {
          giPlace(...gi.live[i], gi.cam.position);
          for (let f = 0; f < 6; f++) {
            gi.cam.quaternion.copy(GI_FACES[f].q);
            gi.cam.updateMatrixWorld();
            rt.viewport.set((i % GI_COLS * 6 + f) * GI_FACE, Math.floor(i / GI_COLS) * GI_FACE, GI_FACE, GI_FACE);
            rt.scissor.copy(rt.viewport);
            renderer.setRenderTarget(rt);
            renderer.clear();
            renderer.render(scene, gi.cam);
          }
        }
        if (glow) gi.glowed = to; else gi.seen = to;
      }
    });
  }

  // Ilumina todo lo que ven y suma cada sonda: un rebote.
  function giLight() {
    giAside(() => {
      giUse(gi.pass === 0 ? giBlack : gi.half);
      giSheets.irisGain.value = gi.scale / giSheets.irisGain.at;
      gi.cam.position.set(0, 0, 0);
      gi.cam.quaternion.identity();
      gi.cam.updateMatrixWorld();
      gi.cam.layers.set(GI_LIT);
      gi.dots.visible = true;
      scene.background = null;
      try {
        renderer.setRenderTarget(gi.sheets[2]);
        renderer.render(scene, gi.cam);
        renderer.setRenderTarget(gi.sums);
        renderer.render(gi.sumScene, gi.cam);
      } finally {
        gi.dots.visible = false;
        gi.cam.layers.set(GI_LAYER);
        giUse(gi.lit);
      }
    });
  }

  // Una sonda pegada a una mancha de luz la cuenta de más: se mezcla con sus
  // vecinas para que no salgan bandas en las paredes.
  function giSmooth({ data, res, known }) {
    let from = data.slice();
    for (const [n, step] of [[res.x, 1], [res.y, res.x], [res.z, res.x * res.y]]) {
      if (n < 3) continue;
      const to = new Float32Array(from.length);
      for (let i = 0; i < from.length / 27; i++) {
        const at = Math.floor(i / step) % n;
        const same = (j) => known[j] ? j : i;
        const a = at > 0 ? same(i - step) : i, b = at < n - 1 ? same(i + step) : i;
        for (let c = 0; c < 27; c++) to[i * 27 + c] = from[i * 27 + c] * 0.5 + (from[a * 27 + c] + from[b * 27 + c]) * 0.25;
      }
      from = to;
    }
    return from;
  }

  // En una sala que no es un rectángulo quedan sondas fuera de ella, y en la
  // rejilla de fuera las hay dentro de las salas: toman la luz de las que
  // tienen al lado, para no colarla por la pared.
  function giFill(data, { res, known: own }) {
    const known = own.slice();
    const axes = [[res.x, 1], [res.y, res.x], [res.z, res.x * res.y]];
    for (let left = known.length; left > 0 && known.includes(false); left--) {
      const found = [];
      known.forEach((ok, i) => {
        if (ok) return;
        const near = [];
        for (const [n, step] of axes) {
          const at = Math.floor(i / step) % n;
          if (at > 0 && known[i - step]) near.push(i - step);
          if (at < n - 1 && known[i + step]) near.push(i + step);
        }
        if (!near.length) return;
        for (let c = 0; c < 27; c++) data[i * 27 + c] = near.reduce((s, j) => s + data[j * 27 + c], 0) / near.length;
        found.push(i);
      });
      if (!found.length) break;
      for (const i of found) known[i] = true;
    }
    return data;
  }

  function giTake(px) {
    gi.live.forEach(([g, n], i) => {
      for (let c = 0; c < 9; c++) for (let k = 0; k < 3; k++) g.data[n * 27 + c * 3 + k] = px[(i * 9 + c) * 4 + k];
    });
    // Pasada entera: a la textura. Cada tercio de coeficientes, en sus capas
    // y con una de más a cada lado para que al mezclar no se junten.
    const W3 = Math.max(...gi.grids.map((g) => g.res.x)), H3 = Math.max(...gi.grids.map((g) => g.res.y));
    const t = giTexture(W3, H3, gi.depth), to = THREE.DataUtils.toHalfFloat, open = to(Math.min(gi.sky, 6e4));
    for (let i = 3; i < t.image.data.length; i += 4) t.image.data[i] = open;
    for (const g of gi.grids) {
      const { res, first } = g, data = giFill(giSmooth(g), g), slice = res.x * res.y;
      for (let s = 0; s < 7; s++) for (let z = -1; z <= res.z; z++) {
        const from = clamp(z, 0, res.z - 1) * slice, into = (first + s * (res.z + 2) + z + 1) * W3 * H3;
        for (let j = 0; j < slice; j++) for (let c = 0; c < 4; c++) {
          const v = s * 4 + c, at = into + Math.floor(j / res.x) * W3 + j % res.x;
          t.image.data[at * 4 + c] = v < 27 ? to(clamp(data[(from + j) * 27 + v], -6e4, 6e4)) : open;
        }
      }
    }
    const base = gi.grids[0], first = gi.pass === 0;
    const doors = gi.doors.map((d) => ({ ...d, rooms: [gi.rooms.indexOf(d.one), gi.rooms.indexOf(d.two)] }));
    if (!first) gi.half.texture.dispose();
    gi.half = { texture: t, res: base.res, box: base.box, outside: base.out ? 1 : 0, rooms: gi.grids.filter((g) => !g.out), doors };
    // Se enseña cuando está completo: a medias, la imagen daría saltos.
    if (++gi.pass < GI_PASSES) return;
    gi.lit.texture.dispose();
    giUse(gi.lit = gi.half);
    gi.mirror = true;
    gi.busy = gi.again;
    gi.again = false;
    gi.pass = 0;
    wake();
  }

  // Un rato de cálculo. Con la escena recién pintada: así las sombras están al
  // día y no se tocan.
  function stepBounce(ms = 24) {
    if (!gi.on || !gi.busy || gi.waiting) return;
    if (!giLooked()) { giSee(ms); return; }
    giLight();
    const job = gi.job, px = new Float32Array(gi.sums.height * 36);
    gi.waiting = true;
    renderer.readRenderTargetPixelsAsync(gi.sums, 0, 0, 9, gi.sums.height, px).then(() => {
      if (job !== gi.job || !gi.waiting) return;
      gi.waiting = false;
      giTake(px);
      // Las sombras siguen al día: el siguiente rebote, sin esperar.
      if (gi.busy && lastDraw > lastLoad) stepBounce(ms);
    }, () => { if (job === gi.job) gi.busy = gi.waiting = false; });
  }

  // Los reflejos cuestan más: cuando ya no cambia nada.
  function settleMirror() {
    if (!gi.on || !gi.mirror || gi.busy) return;
    gi.mirror = false;
    mirrorSet();
    remeasure();
    wake();
  }

  // Para una foto: se termina antes de hacerla.
  function finishBounce() {
    if (!gi.on) return;
    if (gi.waiting) { gi.job++; gi.waiting = false; }
    while (gi.busy) {
      if (!giLooked()) { giSee(1e4); continue; }
      giLight();
      const px = new Float32Array(gi.sums.height * 36);
      renderer.readRenderTargetPixels(gi.sums, 0, 0, 9, gi.sums.height, px);
      giTake(px);
    }
    settleMirror();
  }
  // Las texturas llegan después que la escena: el rebote depende de su color.
  THREE.DefaultLoadingManager.onLoad = () => { wake(); restartBounce(); };

  // ── La imagen (ST.3, ST.4): tono, falso color y profundidad de campo ────
  // Con luz real, 1 es el blanco que satura y el gris medio queda en 0,104
  // (1/(1,2·2^EV)). AgX y ACES lo llevan a una curva de película; el falso
  // color lo pinta por pasos de diafragma respecto a ese gris.
  const GRAY = 0.125 / 1.2;
  let tone = 'linear', falseColor = false, dofOn = true;
  const toneOf = { linear: THREE.NoToneMapping, agx: THREE.AgXToneMapping, aces: THREE.ACESFilmicToneMapping };
  function applyTone() {
    const t = physicalLights ? tone : 'linear';
    renderer.toneMapping = toneOf[t] || THREE.NoToneMapping;
    // La curva pone el gris de 0,18 en su sitio: el nuestro está en 0,104.
    renderer.toneMappingExposure = t === 'linear' ? 1 : 0.18 / GRAY;
  }

  const legend = document.createElement('div');
  legend.style.cssText = 'position:absolute;left:8px;bottom:8px;display:none;gap:2px;font:600 10px -apple-system,system-ui,sans-serif;color:#fff;pointer-events:none';
  const BANDS = [
    [-99, -5, '#7a2ea8', 'negro'], [-5, -2.5, '#2457d6', '−5'], [-2.5, -0.5, null, '−2,5'],
    [-0.5, 0.5, '#3fae4a', 'gris 18 %'], [0.5, 1.5, '#e58fb8', '+1 piel'], [1.5, 2.3, null, '+1,5'],
    [2.3, 2.9, '#f2d43a', '+2,3'], [2.9, 99, '#e0322b', 'quemado'],
  ];
  for (const [, , c, t] of BANDS) {
    const b = document.createElement('span');
    b.textContent = t;
    b.style.cssText = 'padding:2px 5px;border-radius:3px;background:' + (c || '#666') + ';text-shadow:0 1px 1px #0008';
    legend.appendChild(b);
  }
  document.body.appendChild(legend);

  const fx = { rt: null, scene: new THREE.Scene(), cam: new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 1) };
  fx.mat = new THREE.ShaderMaterial({
    uniforms: {
      tShown: { value: null }, tHalf: { value: null }, stage: { value: 0 }, texel: { value: new THREE.Vector2() }, gray: { value: GRAY },
      falseColor: { value: false }, dof: { value: false },
      focus: { value: 3 }, cocScale: { value: 0 }, maxR: { value: 14 },
    },
    vertexShader: 'varying vec2 vUv; void main(){ vUv = uv; gl_Position = vec4(position.xy, 0.0, 1.0); }',
    fragmentShader: `
      uniform highp sampler2D tShown, tHalf; uniform vec2 texel; uniform int stage;
      uniform float gray, focus, cocScale, maxR;
      uniform bool falseColor, dof;
      varying vec2 vUv;
      float cocAt(float z) {
        return clamp(cocScale * abs(z - focus) / max(z, 1e-3), 0.0, maxR);
      }
      // Ruido por píxel para girar el patrón: sin anillos.
      float hash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }
      void main() {
        vec4 own = texture2D(tShown, vUv);
        vec3 c = own.rgb;
        if (dof) {
          float zc = own.a;
          float r0 = cocAt(zc);
          if (stage == 2) {
            // Lo borroso viene a media resolución: de los cuatro vecinos
            // cuentan los que están a la misma distancia, y así el fondo no
            // se tiñe de quien está delante.
            if (r0 > 0.5) {
              ivec2 top = textureSize(tHalf, 0) - 1;
              vec2 at = vUv * vec2(top + 1) - 0.5, f = fract(at);
              vec3 sum = vec3(0.0); float ws = 0.0;
              for (int i = 0; i < 4; i++) {
                ivec2 o = ivec2(i & 1, i >> 1);
                vec4 s = texelFetch(tHalf, clamp(ivec2(floor(at)) + o, ivec2(0), top), 0);
                float w = (o.x == 1 ? f.x : 1.0 - f.x) * (o.y == 1 ? f.y : 1.0 - f.y) + 1e-3;
                w *= max(1e-3, 1.0 - abs(s.a - zc) / (0.1 * zc + 0.02));
                sum += s.rgb * w; ws += w;
              }
              c = mix(c, sum / ws, smoothstep(0.5, 2.0, r0));
            }
          } else if (r0 > 0.5) {
            // Disco de diafragma, muestreado en espiral (64 puntos). Lo de
            // detrás solo entra si también está desenfocado hasta aquí;
            // lo de delante, si su propio disco llega.
            vec3 sum = c; float ws = 1.0;
            float spin = hash(gl_FragCoord.xy) * 6.2832;
            for (int i = 0; i < 64; i++) {
              float fi = float(i);
              float r = sqrt((fi + 0.5) / 64.0) * r0;
              float a = fi * 2.39996 + spin;
              vec2 uv = vUv + vec2(cos(a), sin(a)) * r * texel;
              vec4 s = texture2D(tShown, uv);
              float rs = cocAt(s.a);
              float reach = s.a < zc ? rs : min(rs, r0);
              float w = smoothstep(r - 1.5, r + 0.5, reach);
              sum += s.rgb * w; ws += w;
            }
            c = sum / ws;
          }
        }
        if (stage == 1) { gl_FragColor = vec4(c, own.a); return; }
        if (falseColor) {
          float y = dot(c, vec3(0.2126, 0.7152, 0.0722));
          float s = log2(max(y, 1e-6) / gray);
          float g = clamp(pow(clamp(y / (gray * 6.0), 0.0, 1.0), 0.6), 0.0, 1.0) * 0.85;
          vec3 f = vec3(g);
          if (s < -5.0) f = vec3(0.48, 0.18, 0.66);
          else if (s < -2.5) f = vec3(0.14, 0.34, 0.84);
          else if (s >= -0.5 && s < 0.5) f = vec3(0.25, 0.68, 0.29);
          else if (s >= 0.5 && s < 1.5) f = vec3(0.9, 0.56, 0.72);
          else if (s >= 2.3 && s < 2.9) f = vec3(0.95, 0.83, 0.23);
          else if (s >= 2.9) f = vec3(0.88, 0.2, 0.17);
          gl_FragColor = vec4(f, 1.0);
          #include <colorspace_fragment>
          return;
        }
        // Ya lleva su curva: aquí solo se pasa a sRGB.
        gl_FragColor = vec4(c, 1.0);
        #include <colorspace_fragment>
      }`,
    depthTest: false,
    depthWrite: false,
  });
  // Antes, cada píxel como se ve en pantalla (con su curva y su exposición:
  // así la exposición no cambia al encender el desenfoque, UI.13) y a qué
  // distancia está. El desenfoque mira 64 vecinos por píxel: la curva se
  // calcula una vez y no 64.
  fx.shown = new THREE.ShaderMaterial({
    uniforms: { tColor: { value: null }, tDepth: { value: null }, near: { value: 0.05 }, far: { value: 2000 }, toneMappingExposure: { value: 1 } },
    defines: { CURVE: 'vec3' },
    vertexShader: 'varying vec2 vUv; void main(){ vUv = uv; gl_Position = vec4(position.xy, 0.0, 1.0); }',
    fragmentShader: `
      #include <packing>
      #include <tonemapping_pars_fragment>
      uniform highp sampler2D tColor; uniform highp sampler2D tDepth; uniform float near, far;
      varying vec2 vUv;
      void main() {
        vec3 c = texture2D(tColor, vUv).rgb;
        // Un píxel sin cuentas raras: lo que se sale del medio float (una
        // bombilla, un cono sumado) no puede volverse negro al mezclarse.
        c = c.r == c.r && c.g == c.g && c.b == c.b ? clamp(c, 0.0, 6.0e4) : vec3(0.0);
        #ifndef RAW
          c = clamp(CURVE(c), 0.0, 1.0);
        #endif
        gl_FragColor = vec4(c, -perspectiveDepthToViewZ(texture2D(tDepth, vUv).x, near, far));
      }`,
    depthTest: false, depthWrite: false, toneMapped: false, blending: THREE.NoBlending,
  });
  fx.quad = new THREE.Mesh(new THREE.PlaneGeometry(2, 2), fx.mat);
  fx.scene.add(fx.quad);

  function dropImage(rt) {
    rt.depthTexture.dispose();
    if (rt.shown) rt.shown.dispose();
    if (rt.half) rt.half.dispose();
    rt.dispose();
  }
  function fxTarget(w, h) {
    const pr = renderer.getPixelRatio();
    const W = Math.max(1, Math.floor(w * pr)), H = Math.max(1, Math.floor(h * pr));
    if (fx.rt && fx.rt.width === W && fx.rt.height === H) return;
    // Se guarda el anterior: al parar y arrancar se alternan los dos.
    const other = fx.other;
    fx.other = fx.rt;
    fx.rt = other;
    if (fx.rt && fx.rt.width === W && fx.rt.height === H) return;
    if (fx.rt) dropImage(fx.rt);
    fx.rt = new THREE.WebGLRenderTarget(W, H, { type: THREE.HalfFloatType, samples: 4 });
    fx.rt.depthTexture = new THREE.DepthTexture(W, H);
  }

  // La profundidad de campo de la cámara por la que se mira: el círculo de
  // confusión en el sensor, pasado a píxeles del marco.
  function cocScaleOf(lensMm, tStop, focusM, sensorMm, framePx) {
    if (!dofOn || !lensMm || !tStop || !focusM) return 0;
    const f = lensMm / 1000, s = Math.max(focusM, f * 1.5);
    return (f * f) / (tStop * (s - f)) / ((sensorMm || 24.89) / 1000) * framePx;
  }

  function dofScale() {
    const v = camView;
    if (!v || cam !== camP) return 0;
    const { w, h } = size();
    const boxH = Math.min(h * 0.9, (w * 0.9) / v.aspect);
    return cocScaleOf(v.lensMm, v.tStop, v.focusM, v.sensorMm, boxH * v.aspect * renderer.getPixelRatio());
  }

  // El paso de imagen: lo pintado en [rt] con [camera], a la pantalla (o al
  // trozo de ella que marquen el viewport y el scissor).
  // [fast]: en movimiento, el desenfoque se calcula a media resolución.
  function fxDraw(rt, camera, cocScale, focus, fc, fast) {
    const near = { minFilter: THREE.NearestFilter, magFilter: THREE.NearestFilter };
    rt.shown = rt.shown || new THREE.WebGLRenderTarget(rt.width, rt.height, { type: THREE.HalfFloatType, depthBuffer: false, ...near });
    const s = fx.shown.uniforms, curve = { [THREE.AgXToneMapping]: 'AgXToneMapping', [THREE.ACESFilmicToneMapping]: 'ACESFilmicToneMapping' }[renderer.toneMapping] || '';
    s.tColor.value = rt.texture;
    s.tDepth.value = rt.depthTexture;
    s.near.value = camera.near;
    s.far.value = camera.far;
    s.toneMappingExposure.value = renderer.toneMappingExposure;
    // En falso color se mira la luz, sin curva.
    const defines = fc ? { RAW: 1 } : { CURVE: curve || 'vec3' };
    if (JSON.stringify(defines) !== JSON.stringify(fx.shown.defines)) {
      fx.shown.defines = defines;
      fx.shown.needsUpdate = true;
    }
    const old = renderer.getRenderTarget();
    fx.quad.material = fx.shown;
    renderer.setRenderTarget(rt.shown);
    renderer.render(fx.scene, fx.cam);
    renderer.setRenderTarget(old);
    fx.quad.material = fx.mat;
    const u = fx.mat.uniforms;
    u.tShown.value = rt.shown.texture;
    u.texel.value.set(1 / rt.width, 1 / rt.height);
    u.falseColor.value = fc;
    u.dof.value = cocScale > 0;
    u.cocScale.value = cocScale;
    // Hasta un 2,5 % del alto del marco: un fondo bien desenfocado.
    u.maxR.value = Math.max(10, Math.min(48, rt.height * 0.025));
    u.focus.value = focus;
    u.stage.value = 0;
    if (fast && cocScale > 0) {
      rt.half = rt.half || new THREE.WebGLRenderTarget(Math.ceil(rt.width / 2), Math.ceil(rt.height / 2), { type: THREE.HalfFloatType, depthBuffer: false, ...near });
      u.stage.value = 1;
      u.tHalf.value = null;
      renderer.setRenderTarget(rt.half);
      renderer.render(fx.scene, fx.cam);
      renderer.setRenderTarget(old);
      u.stage.value = 2;
      u.tHalf.value = rt.half.texture;
    }
    renderer.render(fx.scene, fx.cam);
  }

  // ── La sombra de contacto (R.1) ─────────────────────────────────────────
  // Lo que se tapan entre sí las cosas a menos de AO_RADIUS: el pie en el
  // suelo, el mueble contra la pared. Se pinta la profundidad de lo opaco, se
  // mira cuánto cielo queda libre alrededor de cada punto (GTAO, Jimenez 2016)
  // y los materiales lo leen. Las sondas no llegan a esa escala.
  const AO_LAYER = 6, AO_RADIUS = 0.6;
  const ao = { on: true, rt: {}, scene: new THREE.Scene(), depth: new THREE.MeshBasicMaterial({ colorWrite: false, side: THREE.DoubleSide }) };
  ao.find = new THREE.ShaderMaterial({
    uniforms: { tDepth: { value: null }, inv: { value: new THREE.Matrix4() }, size: { value: new THREE.Vector2() }, zoom: { value: 1 } },
    defines: { SLICES: navigator.maxTouchPoints > 1 ? 1 : 2, STEPS: 4, RADIUS: AO_RADIUS.toFixed(2) },
    vertexShader: FULL_QUAD,
    fragmentShader: `
      varying vec2 vUv;
      uniform highp sampler2D tDepth; uniform mat4 inv; uniform vec2 size; uniform float zoom;
      vec3 at(vec2 uv) {
        vec4 q = inv * vec4(vec3(uv, texture2D(tDepth, uv).x) * 2.0 - 1.0, 1.0);
        return q.xyz / q.w;
      }
      void main() {
        if (texture2D(tDepth, vUv).x >= 1.0) { gl_FragColor = vec4(1.0, 6.0e4, 0.0, 1.0); return; }
        vec2 px = 1.0 / size;
        vec3 p = at(vUv);
        vec3 r = at(vUv + vec2(px.x, 0.0)) - p, l = p - at(vUv - vec2(px.x, 0.0));
        vec3 u = at(vUv + vec2(0.0, px.y)) - p, d = p - at(vUv - vec2(0.0, px.y));
        vec3 n = normalize(cross(abs(r.z) < abs(l.z) ? r : l, abs(u.z) < abs(d.z) ? u : d));
        vec3 v = normalize(-p);
        float reach = min(RADIUS * zoom * 0.5 * size.y / -p.z, size.y * 0.25);
        ivec2 c = ivec2(gl_FragCoord.xy);
        float turn = float((((c.x + c.y) & 3) << 2) + (c.x & 3)) / 16.0, shift = float((c.y - c.x) & 3) / 4.0;
        float open = 0.0;
        for (int s = 0; s < SLICES; s++) {
          float phi = (float(s) + turn) * 3.14159265 / float(SLICES);
          vec2 dir = vec2(cos(phi), sin(phi));
          vec3 ortho = vec3(dir, 0.0) - dot(vec3(dir, 0.0), v) * v;
          vec3 axis = normalize(cross(ortho, v));
          vec3 pn = n - axis * dot(n, axis);
          float len = max(length(pn), 1e-4);
          float a = sign(dot(ortho, pn)) * acos(clamp(dot(pn, v) / len, 0.0, 1.0));
          vec2 low = vec2(cos(a + 1.5707963), cos(a - 1.5707963)), hor = low;
          for (int j = 0; j < STEPS; j++) {
            float t = (float(j) + shift + 0.1) / float(STEPS);
            vec2 o = dir * (t * t * reach + 1.3) * px;
            for (int k = 0; k < 2; k++) {
              vec2 q = k == 0 ? vUv + o : vUv - o;
              if (q.x < 0.0 || q.y < 0.0 || q.x > 1.0 || q.y > 1.0) continue;
              vec3 w = at(q) - p;
              float far = length(w);
              float h = dot(w / max(far, 1e-5), v), near = clamp(1.6 * (1.0 - far / RADIUS), 0.0, 1.0);
              if (k == 0) hor.x = max(hor.x, mix(low.x, h, near)); else hor.y = max(hor.y, mix(low.y, h, near));
            }
          }
          float h0 = -acos(clamp(hor.y, -1.0, 1.0)), h1 = acos(clamp(hor.x, -1.0, 1.0));
          open += len * (2.0 * cos(a) + 2.0 * (h0 + h1) * sin(a) - cos(2.0 * h0 - a) - cos(2.0 * h1 - a)) * 0.25;
        }
        // De lejos el alcance es menos de un par de píxeles: se retira.
        open = mix(1.0, clamp(open / float(SLICES), 0.03, 1.0), smoothstep(1.5, 5.0, reach));
        gl_FragColor = vec4(open, -p.z, 0.0, 1.0);
      }`,
    depthTest: false, depthWrite: false, toneMapped: false,
  });
  // El grano se quita con los vecinos de la misma superficie.
  ao.clean = new THREE.ShaderMaterial({
    uniforms: { tAo: { value: null } }, vertexShader: FULL_QUAD,
    fragmentShader: `
      uniform highp sampler2D tAo;
      void main() {
        ivec2 c = ivec2(gl_FragCoord.xy), top = textureSize(tAo, 0) - 1;
        vec2 own = texelFetch(tAo, c, 0).rg;
        float sum = 0.0, all = 0.0;
        for (int y = -2; y < 2; y++) for (int x = -2; x < 2; x++) {
          vec2 s = texelFetch(tAo, clamp(c + ivec2(x, y), ivec2(0), top), 0).rg;
          float w = max(1e-4, 1.0 - abs(s.g - own.g) / (0.05 * own.g + 0.02));
          sum += s.r * w; all += w;
        }
        gl_FragColor = vec4(sum / all, own.g, 0.0, 1.0);
      }`,
    depthTest: false, depthWrite: false, toneMapped: false,
  });
  ao.quad = new THREE.Mesh(new THREE.PlaneGeometry(2, 2), ao.find);
  ao.scene.add(ao.quad);

  function aoTargets(W, H, key) {
    let t = ao.rt[key];
    if (t && t.depth.width === W && t.depth.height === H) return t;
    if (t) { t.depth.depthTexture.dispose(); t.depth.dispose(); t.raw.dispose(); t.out.dispose(); }
    const o = { type: THREE.HalfFloatType, format: THREE.RGBAFormat, minFilter: THREE.NearestFilter, magFilter: THREE.NearestFilter, depthBuffer: false };
    t = { depth: new THREE.WebGLRenderTarget(W, H, { minFilter: THREE.NearestFilter, magFilter: THREE.NearestFilter }), raw: new THREE.WebGLRenderTarget(W, H, o), out: new THREE.WebGLRenderTarget(W, H, o) };
    t.depth.depthTexture = new THREE.DepthTexture(W, H);
    return (ao.rt[key] = t);
  }

  // Prepara la sombra de contacto de lo que ve [camera] y llama a [draw], que
  // pinta la escena. [box]: dónde cae la imagen, en píxeles. [w]×[h]: su
  // tamaño sin la densidad de la pantalla, que es al que se calcula.
  function withContact(camera, box, w, h, key, draw) {
    if (!aoReady || !ao.on || !gi.on || !camera.isPerspectiveCamera) return draw();
    const t = aoTargets(Math.max(1, Math.round(w)), Math.max(1, Math.round(h)), key);
    scene.traverse((o) => {
      if (o.isLight) { if (o.layers.mask & 1) o.layers.enable(AO_LAYER); else o.layers.disable(AO_LAYER); return; }
      if (!o.isMesh) return;
      const m = Array.isArray(o.material) ? o.material[0] : o.material;
      if (o.receiveShadow && m && !m.transparent && m.depthWrite && (o.layers.mask & 1)) o.layers.enable(AO_LAYER);
      else o.layers.disable(AO_LAYER);
    });
    const old = { rt: renderer.getRenderTarget(), mask: camera.layers.mask, shadows: renderer.shadowMap.autoUpdate, before: scene.onBeforeRender };
    try {
      renderer.shadowMap.autoUpdate = false;
      scene.onBeforeRender = () => {};
      scene.overrideMaterial = ao.depth;
      camera.layers.set(AO_LAYER);
      renderer.setRenderTarget(t.depth);
      renderer.clear();
      renderer.render(scene, camera);
    } finally {
      scene.overrideMaterial = null;
      scene.onBeforeRender = old.before;
      camera.layers.mask = old.mask;
      renderer.shadowMap.autoUpdate = old.shadows;
    }
    const u = ao.find.uniforms;
    u.tDepth.value = t.depth.depthTexture;
    u.inv.value.copy(camera.projectionMatrixInverse);
    u.size.value.set(t.depth.width, t.depth.height);
    u.zoom.value = camera.projectionMatrix.elements[5];
    ao.quad.material = ao.find;
    renderer.setRenderTarget(t.raw);
    renderer.render(ao.scene, fx.cam);
    ao.clean.uniforms.tAo.value = t.raw.texture;
    ao.quad.material = ao.clean;
    renderer.setRenderTarget(t.out);
    renderer.render(ao.scene, fx.cam);
    renderer.setRenderTarget(old.rt);
    aoUniforms.irisAo.value = t.out.texture;
    aoUniforms.irisAoBox.value.copy(box);
    try {
      return draw();
    } finally {
      aoUniforms.irisAoBox.value.set(0, 0, 0, 0);
    }
  }
  const aoBox = new THREE.Vector4();

  // Pinta la escena: directo, o pasando por la imagen si hay falso color o
  // desenfoque.
  function renderMain(w, h) {
    // Por la cámara se ve como en su visor: sin conos de luz ni los de las
    // otras cámaras (UI.13).
    const hidden = camView && cam === camP ? [floorGrid, ...cones].filter((o) => o && o.visible) : [];
    hidden.forEach((o) => (o.visible = false));
    try {
      renderScene(w, h);
    } finally {
      hidden.forEach((o) => (o.visible = true));
    }
  }

  // La escena vista desde debajo del suelo, para el reflejo del agua. A media
  // resolución: el agua de la calle no es un espejo de baño.
  const flat = { cam: new THREE.PerspectiveCamera(), rt: null, none: new THREE.DataTexture(new Uint8Array([0, 0, 0, 255]), 1, 1), plane: new THREE.Plane(), v: new THREE.Vector4() };
  flat.none.needsUpdate = true;
  wetUniforms.irisFlat.value = flat.none;
  function flatTarget(w, h) {
    const W = Math.max(2, Math.round(w / 2)), H = Math.max(2, Math.round(h / 2));
    if (!flat.rt) flat.rt = new THREE.WebGLRenderTarget(W, H, { type: THREE.HalfFloatType, generateMipmaps: true, minFilter: THREE.LinearMipmapLinearFilter, magFilter: THREE.LinearFilter });
    else if (flat.rt.width !== W || flat.rt.height !== H) flat.rt.setSize(W, H);
    return flat.rt;
  }
  function dryMirror() {
    wetUniforms.irisWet.value.w = 0;
    wetUniforms.irisFlat.value = flat.none;
  }
  // [w]×[h]: los píxeles de la imagen que se va a pintar con [camera].
  function wetMirror(camera, w, h) {
    dryMirror();
    const wet = wetUniforms.irisWet.value, y = wet.z;
    camera.updateMatrixWorld();
    const eye = new THREE.Vector3().setFromMatrixPosition(camera.matrixWorld);
    if (!wet.x || !camera.isPerspectiveCamera || eye.y <= y + 0.02) return;
    const rt = flatTarget(w, h), c = flat.cam;
    const ahead = new THREE.Vector3(0, 0, -1).transformDirection(camera.matrixWorld), up = new THREE.Vector3(0, 1, 0).transformDirection(camera.matrixWorld);
    c.position.set(eye.x, 2 * y - eye.y, eye.z);
    c.up.set(up.x, -up.y, up.z);
    c.lookAt(c.position.x + ahead.x, c.position.y - ahead.y, c.position.z + ahead.z);
    c.near = camera.near;
    c.far = camera.far;
    c.layers.mask = camera.layers.mask;
    c.updateMatrixWorld();
    c.projectionMatrix.copy(camera.projectionMatrix);
    wetUniforms.irisFlatAt.value.set(0.5, 0, 0, 0.5, 0, 0.5, 0, 0.5, 0, 0, 0.5, 0.5, 0, 0, 0, 1).multiply(c.projectionMatrix).multiply(c.matrixWorldInverse);
    wetUniforms.irisFlatPx.value.set(rt.height * camera.projectionMatrix.elements[5] / 2, rt.height);
    // Corta por el suelo (Lengyel): lo que hay debajo no se refleja.
    flat.plane.setComponents(0, 1, 0, -y - 0.01).applyMatrix4(c.matrixWorldInverse);
    const e = c.projectionMatrix.elements, n = flat.plane.normal, q = flat.v;
    q.set((Math.sign(n.x) + e[8]) / e[0], (Math.sign(n.y) + e[9]) / e[5], -1, (1 + e[10]) / e[14]);
    const k = 2 / (n.x * q.x + n.y * q.y + n.z * q.z + flat.plane.constant * q.w);
    e[2] = n.x * k; e[6] = n.y * k; e[10] = n.z * k + 1; e[14] = flat.plane.constant * k;
    c.projectionMatrixInverse.copy(c.projectionMatrix).invert();
    const old = renderer.getRenderTarget(), ao4 = aoUniforms.irisAoBox.value.clone();
    aoUniforms.irisAoBox.value.set(0, 0, 0, 0);
    try {
      renderer.setRenderTarget(rt);
      renderer.clear();
      renderer.render(scene, c);
    } finally {
      renderer.setRenderTarget(old);
      aoUniforms.irisAoBox.value.copy(ao4);
    }
    wet.w = 1;
    wetUniforms.irisFlat.value = rt.texture;
  }

  function renderScene(w, h) {
    dome.visible = domeOn && cam === camP;
    setOpaque(insideSet());
    wetMirror(cam, w * renderer.getPixelRatio(), h * renderer.getPixelRatio());
    const cocScale = dofScale();
    if (!falseColor && cocScale <= 0) {
      const pr = renderer.getPixelRatio();
      withContact(cam, aoBox.set(0, 0, Math.floor(w * pr), Math.floor(h * pr)), w, h, 'view', () => renderer.render(scene, cam));
      return;
    }
    fxTarget(w, h);
    withContact(cam, aoBox.set(0, 0, fx.rt.width, fx.rt.height), w, h, 'view', () => {
      renderer.setRenderTarget(fx.rt);
      renderer.clear();
      renderer.render(scene, cam);
      renderer.setRenderTarget(null);
    });
    fxDraw(fx.rt, camP, cocScale, camView ? camView.focusM : 3, falseColor, wasMoving);
  }

  // Lo que necesita rigging.js (el montaje por pasos) del visor.
  let onFrame = null;
  const kit = {
    scene, controls, trussOf, post, msg, clamp, lerp,
    trussMaterials: [steel, lattice],
    camera: () => camP,
    center: () => center,
    // [f] devuelve si se está moviendo algo.
    onFrame: (f) => { onFrame = f; },
    touch: () => { lastMove = performance.now(); },
    // Una imagen del encuadre actual, sin cubo ni marcos.
    snapshot(w, h) {
      wake();
      const ratio = renderer.getPixelRatio(), aspect = camP.aspect;
      renderer.setPixelRatio(1);
      renderer.setSize(w, h, false);
      renderer.setViewport(0, 0, w, h);
      camP.aspect = w / h;
      camP.updateProjectionMatrix();
      renderer.clear();
      renderer.render(scene, camP);
      const url = renderer.domElement.toDataURL('image/jpeg', 0.88);
      renderer.setPixelRatio(ratio);
      camP.aspect = aspect;
      resize();
      return url;
    },
  };

  // three.js prepara cada material al pintarlo por primera vez, de uno en uno
  // y con el visor parado: segundos al abrir. Aquí se piden todos a la vez y
  // se sigue con la imagen que había hasta que están.
  const warm = { key: '', since: 0, next: '', asked: 0, hold: 0, ok: false, shown: false, told: false, spare: 0 };
  function askMaterials(camera, target, list) {
    const old = { rt: renderer.getRenderTarget(), auto: renderer.shadowMap.autoUpdate };
    renderer.shadowMap.autoUpdate = false;
    renderer.setRenderTarget(target);
    try {
      renderer.compile({ traverse: (f) => list.forEach(f), traverseVisible() {} }, camera, scene);
    } finally {
      renderer.setRenderTarget(old.rt);
      renderer.shadowMap.autoUpdate = old.auto;
    }
  }
  // Un objeto por material: los demás usan el mismo programa.
  function inUse(camera) {
    const seen = new Set(), list = [];
    scene.traverseVisible((o) => {
      if (!(o.isMesh || o.isLine || o.isPoints || o.isSprite) || !o.layers.test(camera.layers)) return;
      const key = [].concat(o.material).map((m) => m.uuid).join() + !!o.receiveShadow + !!o.isInstancedMesh + !!(o.geometry && o.geometry.attributes.color);
      if (!seen.has(key)) { seen.add(key); list.push(o); }
    });
    return list;
  }
  const allReady = () => renderer.info.programs.every((p) => p.isReady());
  // Si ya se puede pintar esta vista sin pararse.
  function viewReady(w, h, now) {
    if (now < warm.hold) return false;
    const opaque = insideSet(), blur = !!falseColor || dofScale() > 0, key = [lastLoad, opaque, blur, cam.type].join();
    if (key !== warm.key) {
      warm.key = key;
      warm.since = now;
      warm.ok = false;
      dome.visible = domeOn && cam === camP;
      setOpaque(opaque);
      if (blur) fxTarget(w, h);
      askMaterials(cam, blur ? fx.rt : null, inUse(cam));
      if (wetUniforms.irisWet.value.x && !blur) askMaterials(cam, flatTarget(w, h), inUse(cam));
    }
    // Lista una vez, lista: lo que se prepare después para otra cosa no la para.
    return (warm.ok = warm.ok || allReady() || now - warm.since > 10000);
  }
  // Lo mismo para el rebote.
  function bounceReady(now) {
    if (!gi.on) return true;
    const key = lastLoad + '|gi';
    if (key !== warm.next) {
      warm.next = key;
      warm.asked = now;
      giAside(() => {
        askMaterials(gi.cam, gi.sheets[0], inUse(gi.cam));
        gi.dots.visible = true;
        askMaterials(gi.cam, gi.sheets[2], [gi.dots]);
        gi.dots.visible = false;
      });
    }
    return allReady() || now - warm.asked > 10000;
  }

  // Con todo quieto y visto desde fuera, lo que hará falta al entrar en una
  // cámara: las paredes macizas y el techo.
  function readyInside() {
    if (warm.spare === lastLoad || insideSet() || gi.busy || gi.mirror || !(lastScene.cameras || []).length) return;
    warm.spare = lastLoad;
    setOpaque(true);
    try {
      askMaterials(camP, null, inUse(camP));
    } finally {
      setOpaque(false);
    }
  }

  function loop(now) {
    requestAnimationFrame(loop);
    if (paused) return;
    now = now || performance.now();
    const dt = now - lastTick;
    lastTick = now;
    if (anim) anim(now || performance.now());
    if (onFrame) rigBusy = !!onFrame(now);
    stepRecording(now || performance.now());
    if (play) stepPlaying(now || performance.now());
    else if (fly) stepFly(now || performance.now());
    else controls.update();
    // Quieto: resolución completa y menos repintados.
    const moving = inMotion(now, dt);
    if (moving) watchFrames(dt);
    else {
      skip = Math.max(skip, 2);
      if (renderer.getPixelRatio() === fullRatio && now - lastDraw < (gi.busy ? 600 : REST_EVERY)) {
        // El rebote avanza sin repintar lo demás: nada se ha movido.
        if (lastDraw > lastLoad && (giLooked() || now - lastLoad > 200) && bounceReady(now)) stepBounce();
        if (now - lastLoad > 200) settleMirror();
        if (lastScene && now - lastLoad > 1500) readyInside();
        return;
      }
    }
    const ratio = moving ? fullRatio * sharp : fullRatio;
    if (Math.abs(renderer.getPixelRatio() - ratio) > 1e-3) {
      renderer.setPixelRatio(ratio);
      skip = Math.max(skip, 2);
    }
    const { w, h } = size();
    if (!viewReady(w, h, now)) {
      skip = Math.max(skip, 2);
      // La primera vez no hay imagen que dejar puesta: se dice qué pasa.
      if (!warm.shown && lastScene && msg.style.display === 'none') {
        msg.textContent = 'Preparando la imagen…';
        msg.style.display = 'grid';
        warm.told = true;
      }
      return;
    }
    if (warm.told) msg.style.display = 'none';
    warm.told = false;
    warm.shown = warm.shown || !!lastScene;
    lastDraw = now;
    if (selectedBox) selectedBox.update();
    scaleLabels();
    scaleVertices();
    renderer.setViewport(0, 0, w, h);
    renderer.setScissorTest(false);
    renderer.clear();
    // El giro sobre su eje (plano holandés) de la cámara por la que se mira.
    const roll = camView && camView.roll ? camView.roll : 0;
    if (roll) cam.rotateZ(-roll);
    renderMain(w, h);
    if (roll) cam.rotateZ(roll);
    // Por la cámara no hay cubo: no se cambia de vista desde ahí (UI.10).
    if (!camView) {
      const dir = new THREE.Vector3().subVectors(cam.position, controls.target).normalize();
      cubeCam.position.copy(dir.multiplyScalar(3.4));
      cubeCam.up.copy(cam.up);
      cubeCam.lookAt(0, 0, 0);
      renderer.setScissorTest(true);
      renderer.setScissor(w - M - CUBE, h - M - CUBE, CUBE, CUBE);
      renderer.setViewport(w - M - CUBE, h - M - CUBE, CUBE, CUBE);
      renderer.clearDepth();
      renderer.render(cubeScene, cubeCam);
    }
    renderer.setScissorTest(false);
    if (!gi.busy || (now - lastLoad <= 200 && !giLooked()) || !bounceReady(now)) return;
    if (!moving) stepBounce();
    else if (giLooked() || ++gi.turn % 4 === 0) {
      // En movimiento, a sorbos; y esa imagen no cuenta para el ritmo.
      stepBounce(6);
      skip = Math.max(skip, 1);
    }
  }

  // glTF de lo que se ve, en base64, para exportar desde la app.
  // La estructura del set para Unreal (F6.21.3): paredes con sus huecos,
  // techos, cristales, telas, pilares y rigging, cada pieza con su sitio
  // metido en la propia malla (sin transformaciones de nodo), para que el
  // importador de Unreal la deje donde va aunque separe las piezas.
  // En la «luz de siempre» el glTF sigue llevando la intensidad antigua, sin
  // la π que aquí solo sirve para dibujar.
  function gltfExporter() {
    return new THREE.GLTFExporter().register((writer) => ({
      writeNode(o, def) {
        const ext = def.extensions && def.extensions.KHR_lights_punctual;
        if (o.userData && o.userData.tube && ext) delete writer.json.extensions.KHR_lights_punctual.lights[ext.light].range;
        if (!physicalLights && o.isLight && ext) writer.json.extensions.KHR_lights_punctual.lights[ext.light].intensity /= Math.PI;
      },
    }));
  }

  // Para el glTF: el tinte de una textura no puede pasar de 1 (baseColorFactor);
  // si pasa, se baja entero y queda algo más oscuro.
  const exportMats = new WeakMap();
  function forExport(mat, textures) {
    const key = textures ? 'tex' : 'flat';
    let byKind = exportMats.get(mat);
    if (!byKind) { byKind = {}; exportMats.set(mat, byKind); }
    if (byKind[key]) return byKind[key];
    let m = mat;
    const c = mat.color;
    const top = c ? Math.max(c.r, c.g, c.b) : 0;
    const metal = (mat.userData && mat.userData.metal) || 0;
    if (top > 1 || (!textures && mat.map) || metal > mat.metalness) {
      m = mat.clone();
      m.metalness = Math.max(metal, mat.metalness);
      if (top > 1) m.color.multiplyScalar(1 / top);
      if (!textures && mat.map) {
        // Sin texturas: el color medio que da la luz.
        const d = matDefs[mat.userData.irisMat];
        if (d) m.color.setHex(d.rgb, THREE.LinearSRGBColorSpace);
        m.map = m.normalMap = m.roughnessMap = m.metalnessMap = null;
      }
    }
    byKind[key] = m;
    return m;
  }

  function structureGlb() {
    return structureGlbWith(true).catch(() => structureGlbWith(false));
  }

  function structureGlbWith(textures) {
    const out = new THREE.Group();
    for (const g of [...roofs, L.walls, L.glass, L.drapes, L.pillars, L.rig].filter(Boolean)) {
      g.updateWorldMatrix(true, true);
      g.traverse((o) => {
        if (!o.isMesh || !o.geometry) return;
        if (o.userData.iris && o.userData.iris.linked) return;
        const solid = (x) => solidOf.get(x) || x;
        const mat = Array.isArray(o.material) ? o.material.map(solid) : solid(o.material);
        if (!Array.isArray(mat) && mat && mat.blending === THREE.AdditiveBlending) return;
        const geo = o.geometry.clone();
        geo.applyMatrix4(o.matrixWorld);
        const m = new THREE.Mesh(geo, Array.isArray(mat) ? mat.map((x) => forExport(x, textures)) : forExport(mat, textures));
        m.name = o.name || 'IRIS';
        // Uid, clase y material de la pieza: van a los `extras` del glTF.
        if (o.userData.iris) m.userData = { iris: o.userData.iris };
        out.add(m);
      });
    }
    if (!out.children.length) return Promise.resolve(null);
    return new Promise((resolve, reject) => {
      gltfExporter().parse(out, (glb) => {
        const bytes = new Uint8Array(glb);
        let bin = '';
        for (let i = 0; i < bytes.length; i += 0x8000) bin += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
        resolve(btoa(bin));
      }, reject, { binary: true });
    });
  }

  function exportGlb(opts) {
    // Solo la estructura (para el MVR, que lleva los focos aparte), o todo.
    const what = opts && opts.structure
      ? [...roofs, L.walls, L.glass, L.drapes, L.pillars, L.rig].filter(Boolean)
      : [root, scansGroup];
    // Las paredes van con su material de dos caras, no con el de verlas aquí.
    const walls = [];
    setOpaque(false);
    const plain = (m) => {
      const b = bothSides.get(m) || m;
      return b && b.userData.irisMat === RAW_WALL ? wallMat : b;
    };
    L.walls.traverse((o) => {
      if (!o.isMesh) return;
      walls.push([o, o.material]);
      o.material = Array.isArray(o.material) ? o.material.map(plain) : plain(o.material);
    });
    return new Promise((resolve, reject) => {
      gltfExporter().parse(what, (glb) => {
        const bytes = new Uint8Array(glb);
        let bin = '';
        for (let i = 0; i < bytes.length; i += 0x8000) bin += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
        resolve(btoa(bin));
      }, reject, { binary: true });
    }).finally(() => walls.forEach(([o, m]) => (o.material = m)));
  }

  // Cenital ortográfica de un escaneo, a escala, con fondo transparente:
  // la app la pone de fondo en la planta para calcar (F6.12.3). Devuelve
  // el PNG y su rectángulo en metros de la planta (x a la derecha, y hacia
  // abajo, como el lienzo).
  function scanTop(id, maxPx) {
    const w = scanWrappers[id];
    if (!w || !w.children.length) return null;
    w.updateWorldMatrix(true, true);
    const box = new THREE.Box3().setFromObject(w);
    if (box.isEmpty()) return null;
    const sx = box.max.x - box.min.x, sz = box.max.z - box.min.z;
    if (!(sx > 0 && sz > 0)) return null;
    const long = Math.max(sx, sz);
    const px = Math.max(256, Math.min(maxPx || 2048, 4096));
    const W = Math.max(1, Math.round(px * sx / long));
    const H = Math.max(1, Math.round(px * sz / long));
    const tmp = new THREE.Scene();
    const copy = w.clone(true);
    w.matrixWorld.decompose(copy.position, copy.quaternion, copy.scale);
    tmp.add(copy);
    tmp.add(new THREE.AmbientLight(0xffffff, power(0.9)));
    const sunTop = new THREE.DirectionalLight(0xffffff, power(0.5));
    sunTop.position.set(0, 1, 0);
    tmp.add(sunTop);
    const cx = (box.min.x + box.max.x) / 2, cz = (box.min.z + box.max.z) / 2;
    const top = new THREE.OrthographicCamera(-sx / 2, sx / 2, sz / 2, -sz / 2, 0.01, 1000);
    top.position.set(cx, box.max.y + 10, cz);
    top.up.set(0, 0, -1);
    top.lookAt(cx, box.min.y, cz);
    const target = new THREE.WebGLRenderTarget(W, H);
    target.texture.colorSpace = THREE.SRGBColorSpace;
    const clear = new THREE.Color();
    renderer.getClearColor(clear);
    const alpha = renderer.getClearAlpha();
    renderer.setRenderTarget(target);
    renderer.setViewport(0, 0, W, H);
    renderer.setScissorTest(false);
    renderer.setClearColor(0x000000, 0);
    renderer.clear();
    renderer.render(tmp, top);
    const pixels = new Uint8Array(W * H * 4);
    renderer.readRenderTargetPixels(target, 0, 0, W, H, pixels);
    renderer.setRenderTarget(null);
    renderer.setClearColor(clear, alpha);
    target.dispose();
    const canvas = document.createElement('canvas');
    canvas.width = W;
    canvas.height = H;
    const ctx = canvas.getContext('2d');
    const img = ctx.createImageData(W, H);
    // WebGL lee de abajo arriba: se da la vuelta.
    for (let y = 0; y < H; y++) {
      img.data.set(pixels.subarray((H - 1 - y) * W * 4, (H - y) * W * 4), y * W * 4);
    }
    ctx.putImageData(img, 0, 0);
    return JSON.stringify({
      png: canvas.toDataURL('image/png').split(',')[1],
      // En three, x es la x de la planta y z su y hacia abajo, en metros.
      x: box.min.x, y: box.min.z, w: sx, h: sz,
    });
  }

  // Corte horizontal del escaneo a `h` metros del suelo (F6.20 E4): los
  // tramos donde sus triángulos cruzan ese plano, en metros de la planta
  // ([x1, y1, x2, y2, …]), para proponer paredes.
  function scanSlice(id, h) {
    const w = scanWrappers[id];
    if (!w || !w.children.length) return null;
    w.updateWorldMatrix(true, true);
    const out = [];
    const a = new THREE.Vector3(), b = new THREE.Vector3(), c = new THREE.Vector3();
    const cut = (p, q) => {
      const t = (h - p.y) / (q.y - p.y);
      return [p.x + (q.x - p.x) * t, p.z + (q.z - p.z) * t];
    };
    w.traverse((o) => {
      if (!o.isMesh || !o.geometry) return;
      const pos = o.geometry.attributes.position;
      if (!pos) return;
      const index = o.geometry.index;
      const n = index ? index.count : pos.count;
      for (let i = 0; i + 2 < n; i += 3) {
        const ia = index ? index.getX(i) : i;
        const ib = index ? index.getX(i + 1) : i + 1;
        const ic = index ? index.getX(i + 2) : i + 2;
        a.fromBufferAttribute(pos, ia).applyMatrix4(o.matrixWorld);
        b.fromBufferAttribute(pos, ib).applyMatrix4(o.matrixWorld);
        c.fromBufferAttribute(pos, ic).applyMatrix4(o.matrixWorld);
        const pts = [];
        for (const [p, q] of [[a, b], [b, c], [c, a]]) {
          if ((p.y - h) * (q.y - h) < 0) pts.push(cut(p, q));
        }
        if (pts.length === 2) {
          out.push(
            Math.round(pts[0][0] * 1000) / 1000, Math.round(pts[0][1] * 1000) / 1000,
            Math.round(pts[1][0] * 1000) / 1000, Math.round(pts[1][1] * 1000) / 1000,
          );
        }
      }
    });
    return JSON.stringify(out);
  }

  // Recorre los triángulos de un escaneo en el mundo: fn(a, b, c).
  function eachScanTriangle(w, fn) {
    w.updateWorldMatrix(true, true);
    const a = new THREE.Vector3(), b = new THREE.Vector3(), c = new THREE.Vector3();
    w.traverse((o) => {
      if (!o.isMesh || !o.geometry) return;
      const pos = o.geometry.attributes.position;
      if (!pos) return;
      const index = o.geometry.index;
      const n = index ? index.count : pos.count;
      for (let i = 0; i + 2 < n; i += 3) {
        a.fromBufferAttribute(pos, index ? index.getX(i) : i).applyMatrix4(o.matrixWorld);
        b.fromBufferAttribute(pos, index ? index.getX(i + 1) : i + 1).applyMatrix4(o.matrixWorld);
        c.fromBufferAttribute(pos, index ? index.getX(i + 2) : i + 2).applyMatrix4(o.matrixWorld);
        fn(a, b, c);
      }
    });
  }

  // Mediciones del escaneo para el solucionador de estructura (ES.2), en una
  // sola pasada: cortes horizontales cada `step` metros (10 cm) y, por alturas, el
  // área de los triángulos horizontales que miran arriba (suelo, camas,
  // mesas) y abajo (techo). En metros de la planta.
  function scanProfile(id, step) {
    const w = scanWrappers[id];
    if (!w || !w.children.length) return null;
    w.updateWorldMatrix(true, true);
    const box = new THREE.Box3().setFromObject(w);
    if (box.isEmpty()) return null;
    step = Math.max(0.05, step || 0.1);
    const bin = 0.02;
    const y0 = box.min.y;
    const bins = Math.max(1, Math.ceil((box.max.y - y0) / bin) + 1);
    const up = new Float64Array(bins), down = new Float64Array(bins);
    const heights = [];
    for (let h = y0 + step / 2; h < box.max.y; h += step) heights.push(h);
    const slices = heights.map(() => []);
    const e1 = new THREE.Vector3(), e2 = new THREE.Vector3(), nrm = new THREE.Vector3();
    const r = (v) => Math.round(v * 1000) / 1000;
    eachScanTriangle(w, (a, b, c) => {
      e1.subVectors(b, a);
      e2.subVectors(c, a);
      nrm.crossVectors(e1, e2);
      const len = nrm.length();
      if (len > 0) {
        const area = len / 2, ny = nrm.y / len;
        // Horizontal a menos de ~25°.
        if (Math.abs(ny) > 0.9) {
          const k = Math.min(bins - 1, Math.max(0, Math.floor(((a.y + b.y + c.y) / 3 - y0) / bin)));
          if (ny > 0) up[k] += area; else down[k] += area;
        }
      }
      // Solo se cortan las caras que se acercan a la vertical: un suelo en
      // cuesta, una mesa o una cama cortados darían líneas que no son paredes.
      if (len > 0 && Math.abs(nrm.y / len) > 0.5) return;
      const lo = Math.min(a.y, b.y, c.y), hi = Math.max(a.y, b.y, c.y);
      const k0 = Math.max(0, Math.ceil((lo - y0 - step / 2) / step));
      for (let k = k0; k < heights.length && heights[k] < hi; k++) {
        const h = heights[k];
        const pts = [];
        for (const [p, q] of [[a, b], [b, c], [c, a]]) {
          if ((p.y - h) * (q.y - h) < 0) {
            const t = (h - p.y) / (q.y - p.y);
            pts.push(p.x + (q.x - p.x) * t, p.z + (q.z - p.z) * t);
          }
        }
        if (pts.length === 4) slices[k].push(r(pts[0]), r(pts[1]), r(pts[2]), r(pts[3]));
      }
    });
    return JSON.stringify({
      bin, y0, up: Array.from(up, r), down: Array.from(down, r),
      heights: heights.map(r), slices,
    });
  }

  // Rejilla cenital (ES.2): en cada celda de `cell` metros, la altura más
  // alta del escaneo entre `fromY` y `toY` (−1 si no hay nada). Con ella el
  // solucionador encuentra los muebles.
  function scanGrid(id, fromY, toY, cell) {
    const w = scanWrappers[id];
    if (!w || !w.children.length) return null;
    w.updateWorldMatrix(true, true);
    const box = new THREE.Box3().setFromObject(w);
    if (box.isEmpty()) return null;
    cell = Math.max(0.02, cell || 0.1);
    const cols = Math.max(1, Math.ceil((box.max.x - box.min.x) / cell));
    const rows = Math.max(1, Math.ceil((box.max.z - box.min.z) / cell));
    if (cols * rows > 4e6) return null;
    const top = new Float64Array(cols * rows).fill(-1e9);
    // Lo más bajo de cada celda, sin límite de altura: el suelo de la calle.
    const bottom = new Float64Array(cols * rows).fill(1e9);
    const put = (x, y, z) => {
      const i = Math.min(cols - 1, Math.floor((x - box.min.x) / cell));
      const j = Math.min(rows - 1, Math.floor((z - box.min.z) / cell));
      const k = j * cols + i;
      if (y < bottom[k]) bottom[k] = y;
      if (y <= fromY || y >= toY) return;
      if (y > top[k]) top[k] = y;
    };
    eachScanTriangle(w, (a, b, c) => {
      put(a.x, a.y, a.z);
      put(b.x, b.y, b.z);
      put(c.x, c.y, c.z);
      put((a.x + b.x + c.x) / 3, (a.y + b.y + c.y) / 3, (a.z + b.z + c.z) / 3);
    });
    return JSON.stringify({
      x0: box.min.x, y0: box.min.z, cell, cols, rows,
      // Celda vacía: null.
      top: Array.from(top, (v) => (v < -1e8 ? null : Math.round(v * 1000) / 1000)),
      bottom: Array.from(bottom, (v) => (v > 1e8 ? null : Math.round(v * 1000) / 1000)),
    });
  }

  // Puntos del escaneo sin colocar (el mundo de ARKit de la captura, que es
  // el del GLB) llevados a la planta con la colocación del escaneo (ES.2).
  function scanToPlan(id, flat) {
    const w = scanWrappers[id];
    if (!w || !Array.isArray(flat)) return null;
    w.updateWorldMatrix(true, true);
    const v = new THREE.Vector3();
    const out = [];
    for (let i = 0; i + 2 < flat.length; i += 3) {
      v.set(flat[i], flat[i + 1], flat[i + 2]).applyMatrix4(w.matrixWorld);
      out.push(v.x, v.y, v.z);
    }
    return JSON.stringify(out);
  }

  // Lo contrario: puntos de la planta al mundo de la captura (ES.3, para
  // buscar la foto que enseña cada propuesta).
  function planToScan(id, flat) {
    const w = scanWrappers[id];
    if (!w || !Array.isArray(flat)) return null;
    w.updateWorldMatrix(true, true);
    const inv = new THREE.Matrix4().copy(w.matrixWorld).invert();
    const v = new THREE.Vector3();
    const out = [];
    for (let i = 0; i + 2 < flat.length; i += 3) {
      v.set(flat[i], flat[i + 1], flat[i + 2]).applyMatrix4(inv);
      out.push(v.x, v.y, v.z);
    }
    return JSON.stringify(out);
  }

  window.iris = {
    kit,
    // La animación de las marcas (UI.14): [{id, at:[x,y], dir:[x,y]}].
    pose(list) {
      lastMove = performance.now();
      setPoses(list);
    },
    // El pellizco del trackpad, desde la app (UI.10): en el Mac, Flutter se
    // queda el gesto y lo manda aquí con su factor (k < 1 acerca).
    pinch(k) {
      if (camView && !fly && Number.isFinite(k) && k > 0) {
        // Por la cámara, el pellizco avanza o retrocede: el encuadre (la
        // óptica) no cambia.
        const f = new THREE.Vector3();
        cam.getWorldDirection(f);
        pilotMove(f.multiplyScalar((1 - k) * 4));
        return;
      }
      if (camView || fly || !controls.enabled) return;
      hostPinchAt = performance.now();
      pinchZoom(k);
    },
    // Una pieza soltada desde la biblioteca (UI.7): el punto del suelo bajo
    // (x, y) del visor, como si se hubiera tocado al colocar.
    placeAtScreen(x, y) {
      const p = onPlane({ clientX: x, clientY: y }, 0);
      if (p) post({ type: 'place', x: p.x, y: -p.z });
    },
    load,
    // La app va a pedir una vista nada más cargar (el VF, una cámara): no se
    // prepara antes la general, que no se llegaría a ver.
    hold() { warm.hold = performance.now() + 800; },
    scanToPlan,
    planToScan,
    scanTop,
    scanSlice,
    scanProfile,
    scanGrid,
    // Un escaneo que acaba de llegar a este equipo: se olvida lo cargado (o
    // el fallo) y se vuelve a pedir con la escena de antes.
    rescan: (file) => {
      delete scanCache[file];
      for (const id of Object.keys(scanWrappers)) {
        const w = scanWrappers[id];
        if (w.userData.file !== file) continue;
        scansGroup.remove(w);
        const i = picks.indexOf(w);
        if (i >= 0) picks.splice(i, 1);
        delete scanWrappers[id];
      }
      if (lastScene) load(lastScene);
    },
    view: (v) => setView(v),
    cameraStill,
    select: (id) => highlight(id),
    floor: (f) => setFloorLight(f),
    exportGlb,
    structureGlb,
    // Miniaturas que manda la app: {clave: dataURL}. El atrezzo se rehace
    // con ellas cuando están cargadas.
    thumbs: (map) => {
      const keys = Object.keys(map || {});
      let pending = keys.length;
      for (const key of keys) {
        const img = new Image();
        img.onload = () => {
          const tx = new THREE.Texture(img);
          tx.colorSpace = THREE.SRGBColorSpace;
          tx.needsUpdate = true;
          if (thumbTex[key]) thumbTex[key].dispose();
          thumbTex[key] = tx;
          if (--pending === 0 && lastScene) load(lastScene);
        };
        img.onerror = () => { if (--pending === 0 && lastScene) load(lastScene); };
        img.src = map[key];
      }
    },
    set: (o) => {
      wake();
      if (o.snap) for (const k of ['move', 'rotate', 'scale']) if (typeof o.snap[k] === 'number') snap[k] = o.snap[k];
      if ('scalable' in o) {
        scalableIds = new Set(o.scalable || []);
        if (selectedId) highlight(selectedId);
      }
      if ('gizmo' in o) setGizmoMode(o.gizmo);
      if ('vertices' in o) setVertices(o.vertices);
      if ('draw' in o) setDrawing(o.draw || null);
      if ('calco' in o) setCalco(o.calco);
      if ('guides' in o) setGuides(o.guides);
      if ('record' in o) setRecording(!!o.record);
      if ('play' in o) setPlaying(o.play);
      if (o.finishDraw) finishDraw();
      if ('cones' in o) { showCones = !!o.cones; cones.forEach((c) => (c.visible = showCones || !!c.userData.haze)); }
      if ('roof' in o) { showRoof = !!o.roof; roofs.forEach((r) => (r.visible = showRoof)); }
      if ('ortho' in o) setOrtho(!!o.ortho);
      if (o.nav) navMode = o.nav === 'orbit' ? 'orbit' : 'unreal';
      if (o.bg) {
        baseBg = o.bg;
        const env = lastScene && lastScene.environment && lastScene.environment.kind;
        if (!env || env === 'interior') scene.background = new THREE.Color(o.bg);
      }
      if ('names' in o) { showNames = !!o.names; updateLabels(); }
      if ('place' in o) setPlacing(!!o.place);
      if ('brush' in o) brushing = !!o.brush;
      if ('tone' in o) { tone = o.tone in toneOf ? o.tone : 'linear'; applyTone(); }
      if ('falseColor' in o) { falseColor = !!o.falseColor; legend.style.display = falseColor ? 'flex' : 'none'; }
      if ('dof' in o) dofOn = !!o.dof;
      if ('paused' in o && paused !== !!o.paused) {
        paused = !!o.paused;
        // Con el otro visor parado o andando cambia lo que da de sí la GPU.
        slowAt = slowSharp = 0;
        remeasure();
      }
      if ('measure' in o) {
        measuring = !!o.measure;
        if (!measuring) clearMeasure();
      }
      if (o.show) {
        for (const name of LAYERS) {
          if (name in o.show) {
            shown[name] = !!o.show[name];
            if (L[name]) L[name].visible = shown[name];
          }
        }
        // Sin focos no hay conos.
        if ('fixtures' in o.show) cones.forEach((c) => (c.visible = (showCones || !!c.userData.haze) && shown.fixtures));
        updateLabels();
      }
    },
  };

  resize();
  loop();
  msg.textContent = 'Esperando la planta…';
  post({ type: 'ready' });
})();
