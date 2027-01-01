// Surface gradients use the static local coordinates. A floating speckle
// in world space is very visible on the mobile corners of the mouth.
float3 oralTissue(Vertex s,float3 eye,float vis,float3 sun,constant View& v) {
    float3 p=s.rest;
    float x=abs(p.x);
    float z=(p.y-9.9)*.2079117+(p.z-5.335)*.9781476;
    float3 n=normalize(s.n);
    // The inner rim reverses its facing as it turns into the throat.
    if(dot(n,eye)<0.)n=-n;
    float grain=pores(p*117.);
    float patch=leather(float2(p.x,z+p.y*.45)*38.);
    float tex=.68*grain+.32*patch;
    float3 wet=normalize(n+float3(.097*(tex-.5),.077*(pores(p*127.)-.5),.0));
    float3 R=reflect(-eye,wet);
    float soft=pow(saturate(dot(R,normalize(float3(-.46,.82,.67)))),11.);
    float sheen=pow(saturate(dot(R,sun)),78.);
    float3 upper=rotateY(v.mouth[0].xyz,v.motion.y);
    float3 lower=rotateY(v.mouth[1].xyz,v.motion.y);
    float distance=max(0.f,3.64-z);
    float reflectedGap=min(s.strand.x-distance*dot(upper,R),s.strand.y+distance*dot(lower,R));
    float clearance=smoothstep(-.03,.11,reflectedGap);
    float fres=pow(1.-saturate(dot(eye,n)),4.);
    if(s.uv.x<2.) {
        float fold=smoothstep(-1.,-.12,s.uv.y);
        float edge=smoothstep(.46,.96,s.uv.y);
        // Signed distances to the two jaw planes come from the same
        // posed geometry as the tooth cut. Their sum is the local opening.
        float aperture=smoothstep(.002,.19,s.strand.x+s.strand.y);
        float film=smoothstep(-.72,-.13,s.uv.y)*(1.-smoothstep(.04,.65,s.uv.y));
        // The lip stretches around the teeth. Its transverse folds are
        // tied to the rest margin. Recover the normal in the current pose,
        // filtering those folds out once their spacing drops below two pixels.
        float2 chart=float2(p.x+.32*(3.7-z)*sign(p.x)*smoothstep(.12,.37,x),s.uv.y*.11);
        float2 grainUV=chart*float2(47.,13.);
        float width=max(length(dfdx(grainUV)),length(dfdy(grainUV)));
        float resolve=1.-smoothstep(.14,.5,width);
        float folds=leather(grainUV+float2(.18*sin(32.*chart.y+41.*p.x),0.));
        float fluid=valueNoise(chart*float2(8.,16.));
        float3 coat=reliefNormal(n,dfdx(s.p),dfdy(s.p),
                 dfdx(folds)*.00135*resolve,dfdy(folds)*.00135*resolve);
        float3 glint=reflect(-eye,coat);
        float3 lining=mix(float3(.007,.003,.003),float3(.084,.019,.023),aperture);
        float3 lip=mix(lining,float3(.023,.016,.015),fold);
        lip*=.81+.32*fluid+.18*resolve*(folds-.5);
        float moisture=.39*pow(saturate(dot(glint,normalize(float3(-.46,.82,.67)))),18.)
                         +.89*pow(saturate(dot(glint,sun)),105.);
        // The lip turns down and catches a broad, dim reflection off the floor.
        float bounce=pow(saturate(dot(R,normalize(float3(-.27,-.66,.72)))),21.);
        float foldLine=exp(-36.*pow(abs(s.uv.y+.18+.059*sin(39.*p.x)),2.));
        moisture+=bounce*.35+foldLine*(.05+.29*patch);
        float3 rgb=lip*(.79+.46*tex+.3*saturate(dot(n,sun)));
        // Shallow ridges are perpendicular to the lip edge. The wet
        // reflection breaks into patches rather than a full glossy outline.
        float ribs=sin(p.x*173.+9.*z+3.*patch)*sin(p.x*122.+29.*z);
        float rough=.58+.36*fluid+.26*resolve*(ribs+grain-.5);
        float highlight=pow(saturate(dot(glint,normalize(float3(-.53,.34,.76)))),48.);
        float glaze=(.108*moisture+.014*fres+.058*highlight)*rough*(.20+.80*film);
        rgb+=float3(.82,.84,.92)*glaze*(.39+.61*vis)*(.68+.32*aperture);
        // A moist ridge follows the inner fold, continuing through both
        // corners. Use the emitters that are visible in the eyes and enamel.
        float streak=exp(-20.*pow(abs(s.uv.y+.155+.12*(fluid-.5)),2.));
        float wetness=film*(.42+.58*streak)*(.35+.65*fluid);
        float3 source=eyeIncident(s.p,glint,mix(.17,.059,wetness),v);
        float spec=.015+.062*pow(1.-saturate(dot(coat,eye)),4.);
        rgb+=source*spec*wetness*(.48+.52*vis)*(.49+.51*aperture);
        // The occlusion rises rapidly behind the canine.
        float pocket=smoothstep(2.84,3.59,z)*(1.-.55*edge);
        float3 baseLip=rgb*(.31+.69*fold)*(.54+.46*pocket);
        // Soft undercoat behind the moving hairs. The inner fold stays bare.
        float2 guide=vellus_guide(float2(z+.32*x,p.y-.32*z)*13.f,756u);
        float root=smoothstep(.34f,.86f,s.uv.y+.09f*guide.y)*smoothstep(.25f,.54f,x);
        float3 fur=velvet(float3(.47,.401,.34),s.p,n,eye,vis,.4,v);
        return mix(baseLip,fur*(.57f+.09f*guide.x+.13f*(tex-.5f)),root);
    }
    // The gum ridges curve behind the lip and embrace the crowns.
    // Shade in the jaw frame. Dorsal surfaces become visible at a bark.
    float aperture=smoothstep(.005,.35,s.strand.x+s.strand.y);
    if(s.uv.x>3.) {
        float high=smoothstep(-.19,.98,s.uv.y);
        float crown=pow(saturate(s.uv.y),5.);
        float lit=saturate(.29+.64*dot(n,sun)+.19*dot(n,eye));
        float gum=smoothstep(3.06,3.65,z);
        // Trace the six incisor necks in the same frame as dentition().
        // The distance between them increases towards each canine.
        float mandible=step(4.f,s.uv.x);
        float arch=x/mix(1.f,.89f,mandible);
        float seat=min(min(abs(arch-.051f),abs(arch-.155f)),abs(arch-.265f));
        float teeth=1.f-smoothstep(.269f,.334f,arch);
        float ridge=teeth*(1.f-smoothstep(.004f,.053f,seat));
        float2 coord=float2(p.x,(p.y-9.9f)*.9781476f-(p.z-5.335f)*.2079117f);
        float2 local=coord*float2(18.f,23.f);
        float cloud=valueNoise(local+mandible*3.f);
        float margin=s.uv.y+.065f*(cloud-.5f)+.18f*ridge;
        float collar=smoothstep(.66f,1.07f,margin);
        float stipple=leather(local*float2(2.4f,1.65f));
        float grainFade=1.f-smoothstep(.11f,.41f,max(length(dfdx(local)),length(dfdy(local))));
        float height=.0052f*ridge+.0013f*cloud+.0011f*stipple;
        float3 tissue=reliefNormal(n,dfdx(s.p),dfdy(s.p),
                 grainFade*dfdx(height),grainFade*dfdy(height));
        float3 reflection=reflect(-eye,tissue);
        float3 blood=mix(float3(.008,.002,.003),float3(.189,.047,.059),gum*(.16+.66*high));
        blood*=mix(.69,1.15,ridge*.48+.52*cloud);
        blood*=1.f+.21f*(stipple-.5f)*grainFade;
        blood=mix(blood,blood*float3(1.29f,1.53f,1.35f),collar);
        // A moist meniscus carries the same panel as the enamel across
        // the brighter side of the arch, where it is visible above the lip.
        float area=smoothstep(.05,.40,s.strand.x+s.strand.y)*gum;
        float glisten=pow(saturate(dot(reflection,normalize(float3(-.31,.54,.81)))),32.);
        float film=(.23f+.77f*high)*(.32f+.68f*cloud)*area;
        float wetEdge=(.021*soft+.063*sheen+.016*fres)*(.23+.77*crown);
        float3 rgb=blood*(.57+.31*lit+.31*tex)+wetEdge*(.53+.7*patch);
        rgb+=.039*eyeIncident(s.p,reflection,.073,v)*(.25+.75*crown)*clearance*vis;
        rgb+=float3(.038,.030,.026)*film*glisten;
        rgb*=1.f-.28f*smoothstep(.83f,1.12f,margin)*ridge;
        // The gingival valley below the crown is in partial shade.
        float valley=smoothstep(-.2,.64,s.uv.y);
        return rgb*(.22+.78*aperture)*(.57+.43*valley);
    }
    // These coordinates are bound to the blade, including the asymmetric
    // centreline of its horizontal sections. The longitudinal channel
    // becomes shallower as the two banks meet at the curled tip.
    float h=(p.y-9.9)*.9781476-(p.z-5.335)*.2079117;
    float run=clamp((z-2.960)/.533,-1.,1.);
    float mid=p.x-run*(.010*run-.006);
    float crest=smoothstep(-.29,.35,s.uv.y);
    float front=smoothstep(2.58,3.54,z);
    float reveal=s.strand.z;
    // Finite lip rolls. Measure clearance in each posed arch independently.
    // The infinite tooth-cut planes alone would shadow a free hanging tip.
    float4 hinge=float4(0.,9.040573,7.958004,1.);
    float3 pivot=globalPoint(float3(dot(hinge,v.face[0]),dot(hinge,v.face[1]),
                                    dot(hinge,v.face[2])),v);
    float3 lateral=rotateY(float3(v.face[0].x,v.face[1].x,v.face[2].x),v.motion.y);
    float3 blade=s.p-pivot;
    float sideReach=abs(dot(blade,lateral));
    float pastCorner=max(0.,sideReach-.598);
    float arc=saturate(sideReach/.598);
    float inset=arc*arc*(.111+.253*arc*arc);
    float2 depth=float2(dot(blade,cross(lateral,upper)),dot(blade,cross(lateral,lower)));
    float2 overhang=max(float2(0.),depth+inset-float2(1.334,1.212));
    float2 clearanceYZ=s.strand.xy+float2(.023,.091);
    float2 d2=overhang*overhang+clearanceYZ*clearanceYZ+pastCorner*pastCorner;
    // A broad penumbra below the muzzle and a tighter fold over the chin.
    float2 cover=float2(.069,.028)/(float2(.069,.028)+d2);
    float openSky=(1.-.49*cover.x)*(1.-.33*cover.y);
    float seam=mid+.0024*sin(15.*z+3.*s.uv.y);
    float width=mix(.016,.008,smoothstep(.48,.97,run));
    float channel=smoothstep(-.17,.27,s.uv.y)*(1.-smoothstep(.37,.954,run));
    // Match the variance of a one-pixel box filter and conserve the
    // integrated darkness of the groove as it becomes subpixel.
    float2 across=float2(dfdx(seam),dfdy(seam));
    float sigma=sqrt(width*width+dot(across,across)/6.);
    float groove=channel*(width/sigma)*exp(-seam*seam/(sigma*sigma));
    float dist=abs(seam)-.059;
    float bank=channel*exp(-240.*dist*dist);
    // The upper and rolled faces have different projections. Filter
    // both the relief and its albedo before subpixel papillae shimmer.
    float2 chart=float2(mid,z-.77*h);
    float2 roll=float2(mid,h+.62*z);
    float bend=1.-smoothstep(.05,.58,s.uv.y);
    float footprint=mix(length(fwidth(chart)),length(fwidth(roll)),bend);
    float fine=1.-smoothstep(.003,.013,footprint);
    float coarse=1.-smoothstep(.011,.034,footprint);
    float papilla=mix(leather(chart*float2(104.,77.)),leather(roll*float2(92.,91.)),bend);
    float ripples=mix(valueNoise(chart*float2(39.,23.)),valueNoise(roll*float2(45.,32.)),bend);
    float veins=valueNoise(chart*float2(17.,10.));
    float high=fine*(papilla-.5), low=coarse*(ripples-.5);
    // Differentiate the surface at fixed footprint. Taking a screen
    // derivative of the filtered height would nest Metal derivatives.
    float2 dGroove=(-2.*seam*groove/(sigma*sigma))*across;
    float2 slope=.00092*fine*float2(dfdx(papilla),dfdy(papilla))
                +.0026*coarse*float2(dfdx(ripples),dfdy(ripples))
                -.0052*dGroove+.0021*float2(dfdx(bank),dfdy(bank));
    float3 N=reliefNormal(n,dfdx(s.p),dfdy(s.p),slope.x,slope.y);
    float glow=pow(saturate(.5+.5*dot(N,sun)),1.35);
    float halo=pow(1.-saturate(dot(eye,N)),3.);
    float3 reflection=reflect(-eye,N);
    // Layer a warmer transmitted colour over the deep red lining.
    // The exposed rim is thinner and receives more scattered light.
    float outside=smoothstep(2.72,3.42,z);
    float floorGap=smoothstep(.11,.31,s.strand.y);
    float side=1.-smoothstep(.115,.317,x);
    float occlusion=(.29+.71*floorGap)*(.53+.47*outside)*(.52+.48*side);
    float3 base=mix(float3(.043,.005,.009),float3(.482,.119,.146),front);
    float3 pigment=base*(.75+.31*crest);
    float rim=1.-smoothstep(.03,.51,abs(s.uv.y));
    float thin=.39*rim+.61*front;
    float3 flesh=mix(float3(.434,.161,.198),float3(.748,.291,.363),thin);
    float scatter=.41+.90*smoothstep(2.75,3.54,z)+.25*rim;
    // Ease the wet rim into the dorsal surface. Material coordinates keep
    // tiny changes of thickness attached during a change of camera or roll.
    float lipBand=s.uv.y-.046*(veins-.5);
    float2 bandSlope=float2(dfdx(lipBand),dfdy(lipBand));
    float bandWidth=sqrt(.102*.102+dot(bandSlope,bandSlope)/6.);
    float margin=(.102/bandWidth)*exp(-lipBand*lipBand/(bandWidth*bandWidth));
    flesh+=float3(.138,.079,.089)*margin;
    pigment=mix(pigment,flesh*scatter,reveal);
    pigment*=1.+.21*high+.25*low+.19*(veins-.5);
    pigment*=1.-.44*groove+.110*bank;
    occlusion=mix(occlusion,.57+.18*front+.095*smoothstep(.12,.32,x),reveal);
    occlusion*=mix(1.,openSky,reveal);
    float fill=.81+.09*glow+.095*vis*glow+.13*halo;
    // The lower face sees the darker ground. Give the free edge a broad
    // turn into shadow instead of carrying the dorsal colour around it.
    float dorsal=smoothstep(-.49,.32,dot(N,lower));
    fill*=mix(1.,.80+.17*dorsal+.14*glow,reveal);
    // The palate screens overhead fill. The open lateral side admits
    // more skylight when the jaw rolls out from under the muzzle.
    float lateralSky=smoothstep(.115,.455,abs(v.face[1].x));
    // The upper arch darkens the root even when the outer bank
    // is lit. The lower turn remains visible at a grazing angle.
    float vault=1.-smoothstep(1.18,1.61,depth.y+.50*inset);
    float roofShade=mix(.81,.98,lateralSky)*(1.-.49*vault);
    occlusion*=mix(1.,roofShade,reveal);
    float3 bleed=pigment*float3(.129,.038,.026)*(1.-occlusion);
    // Light through the free edge. The soft rim is thin near the
    // material boundary and faces away from the key as it rolls.
    // Use the moving normal for path length, rest coordinates for width.
    float facing=saturate(dot(N,eye));
    float edgePath=(.19+.81*abs(s.uv.y))/max(.19,facing);
    float backlight=saturate(.5-.5*dot(N,sun))*saturate(.5-.5*dot(eye,sun));
    float transmission=outside*reveal*vis*backlight*(.28+.72*clearance);
    float3 through=exp(-float3(.94,2.95,3.6)*edgePath);
    float3 result=pigment*fill*occlusion+bleed;
    result+=through*float3(.125,.077,.068)*transmission*v.lightColor.rgb*v.key.w;
    result*=.58+.52*v.sky.w;
    // A thin water film carries the specular return. Reduce the
    // diffuse component as that film closes over the ridges.
    // Moisture coalesces between the papillae. Roughness broadens
    // reflected emitters where the surface film is interrupted.
    float film=smoothstep(.18,.72,veins-.58*high+.42*low);
    float roughness=mix(.249,.055,film)+.041*groove;
    roughness=mix(roughness,.088,margin*reveal*film);
    result*=mix(float3(1.),float3(.712,.744,.748)*(1.-.055*film),reveal);
    float3 incident=eyeIncident(s.p,reflection,roughness,v);
    incident/=1.+.071*incident;
    float specular=pow(saturate(dot(reflection,sun)),mix(28.,70.,film));
    float fresnel=.021+.175*halo;
    float flux=(.23+.77*clearance)*(.48+.52*vis)*(.63+.37*outside);
    flux*=mix(1.,openSky,reveal);
    // The meniscus is a narrow wet ridge, interrupted where the rim rolls
    // away from the light. Use the same incident field as the enamel.
    // A rounded edge has a wider subsurface shoulder than its surface glint.
    // Blend into the ventral face with a soft shadow under the lit shoulder.
    float shoulder=exp(-14.*lipBand*lipBand);
    float ridge=margin*reveal*openSky*(.27+.73*film);
    float skim=pow(1.-facing,2.);
    float scatterBand=shoulder*(.55+.45*glow)*(.85+.30*low);
    result*=1.-.21*reveal*(1.-dorsal)*(1.-shoulder);
    result+=reveal*openSky*scatterBand*float3(.084,.033,.031);
    result+=incident*ridge*(.073+.12*skim)*(.45+.55*vis);
    result+=fresnel*(.32+1.71*film*film)*(incident+v.lightColor.rgb*(specular*vis*v.key.w))*flux
           *(.62+.38*crest)*(1.-.58*groove);
    return result*(.77+.23*front)*(.37+.63*aperture);
}
