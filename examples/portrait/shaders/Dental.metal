// The two UV components travel with each crown. U follows the transverse
// lobes. The twenty guarded V intervals encode both identity and axial
// growth. Nothing in this field is time varying or camera aligned.
float3 enamel(Vertex in,float3 n,float3 eye,float vis,float3 sun,constant View& v){
    float u=clamp((in.uv.x-.938)/.040,-1.,1.);
    float lane=(in.uv.y-.125)*160.;
    float id=floor(lane);
    float t=saturate((fract(lane)-.12)/.76);
    float position=fmod(id,5.);
    float lowerArch=step(10.,id);
    float deep=step(2.5,position);
    float tone=.5+.5*cos(2.74*id+1.061);
    float wear=.5+.5*sin(.31+2.33*id);
    float depth=(in.rest.y-9.9)*.2079117+(in.rest.z-5.335)*.9781476;
    float gap=min(in.strand.x,in.strand.y);
    float root=1.-smoothstep(.295,.78,t);
    float end=smoothstep(.79+.05*tone,.993,t);
    float edge=smoothstep(.26,.97,abs(u))*(1.-end);
    // Enamel relief follows the long flutes. Suppress unresolved ridges at
    // distance and include the lost slope in the width of the wet return.
    float2 chart=float2(u+.026*sin(4.2*t+id),t);
    float2 cell=chart*float2(1.45,3.86);
    float px=max(length(dfdx(cell)),length(dfdy(cell)));
    float filter=1.-smoothstep(.12,.56,px);
    float flute=.5+.5*cos(7.2*chart.x+.35*sin(id)-.4*t);
    float ripple=valueNoise(float2(7.*u,18.*t)+id*4.);
    float height=.00061*flute+.00017*ripple;
    float gain=filter*(1.-.72*end);
    float3 N=reliefNormal(normalize(in.n),dfdx(in.p),dfdy(in.p),
                   gain*dfdx(height),gain*dfdy(height));
    float facing=dot(N,eye);
    float V=saturate(facing);
    float3 R=reflect(-eye,N);
    // More visible dentine near the narrower root. The translucent tip
    // picks up a little cooler sky, and less diffuse energy, than the neck.
    float3 ivory=mix(float3(.568,.444,.330),float3(.753,.685,.597),tone);
    ivory*=1.-.079*deep-.053*wear+.051*lowerArch;
    float3 dentine=mix(ivory,float3(.392,.219,.132),root);
    dentine*=1.+filter*(.106*(flute-.5)+.054*(ripple-.5))*(1.-end);
    float3 cap=mix(dentine,float3(.399,.426,.437),.62*end+.14*edge);
    // Intersect a short outward ray with both animated lip planes. A high
    // source behind the upper lip is weaker than the soft horizon fill.
    float3 upper=rotateY(v.mouth[0].xyz,v.motion.y);
    float3 lower=rotateY(v.mouth[1].xyz,v.motion.y);
    float reach=.103+.089*deep;
    float sunGap=min(in.strand.x-reach*dot(upper,sun),in.strand.y+reach*dot(lower,sun));
    float filmGap=min(in.strand.x-reach*dot(upper,R),in.strand.y+reach*dot(lower,R));
    float direct=smoothstep(-.046,.066,sunGap);
    float window=windowLight(in.p,v);
    float3 room=normalize(float3(.47,.22,.81));
    float3 sky=v.sky.rgb*(.49+.42*saturate(N.y+.27)+.45*saturate(dot(N,room)));
    float3 key=v.lightColor.rgb*(v.key.w*vis*window);
    float3 soft=key*saturate(.22+.78*dot(N,sun))*(.14+.86*direct);
    float3 tissue=float3(.119,.046,.024)*(.39+.80*root+.25*edge);
    float3 lit=cap*(sky+.36*soft+tissue)*(.67+.33*V);
    // Film and the broader moist lip rim reflect the same area lighting
    // as the eyes. Taper both along submerged and occluded surfaces.
    float damp=.55+.26*tone+.19*valueNoise(cell*.57+4.*id);
    float blur=.093-.056*damp+.095*(1.-filter);
    float3 environment=eyeIncident(in.p,R,blur,v);
    float fresnel=.029+.21*pow(1.-V,4.);
    float reflection=smoothstep(-.054,.064,filmGap)*smoothstep(.02,.39,facing);
    lit+=fresnel*damp*environment*reflection*(.66+.40*vis);
    float back=.081+.919*smoothstep(3.28,3.595,depth);
    float3 collar=float3(.057,.013,.011)*(.39+.61*back);
    float socket=.20+.80*smoothstep(.007,.101,gap);
    float interstitial=(1.-.48*edge)*(1.-.44*root);
    // At partial closure the far lip intercepts the tip. Narrowed
    // crowns clear the opposing arch sooner than the long canines.
    float clearance=mix(in.strand.y,in.strand.x,lowerArch);
    float recess=smoothstep(0.,mix(.028,.065,deep),clearance);
    // Occlusion from the gum socket varies along the cutting ridge.
    // A narrow dark band goes into the root, the enamel above it stays
    // warm enough to read in the shadow cast by the upper lip.
    float neck=exp(-.5*pow(abs(gap-.022-.012*flute)/.019,2.));
    float screen=mix(.57,1.,smoothstep(.013,.096,gap));
    lit*=screen*(1.-.19*neck)*(.91+.09*tone);
    collar+=float3(.096,.019,.025)*neck*(.69+.31*ripple);
    // A little transmitted light reaches the shorter exposed crowns below
    // the tongue. Maintain the darker contact crescent at each gumline.
    float lowerIncisor=lowerArch*(1.f-deep);
    float inner=lowerIncisor*smoothstep(.46f,.91f,t)*smoothstep(.012f,.052f,gap);
    float3 translucent=inner*cap*sky*(.18f+.44f*V);
    float3 shaded=mix(collar,(lit+translucent)*back*interstitial,socket*smoothstep(-.19,.36,facing));
    return mix(float3(.019,.003,.004),shaded,recess);
}
