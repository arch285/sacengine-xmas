// Local Christmas theme, enabled by --local-christmas.
//
// Client-side and visual only: snow on the ground and on scenery, drifts,
// lights and decorations, falling snow (F9 cycles its styles), winter light,
// wizard hats, Santa Buta on a sleigh and Sorcha's outfit. The simulation,
// the network protocol, maps and game data are never changed.
module xmas;

import core.time : Duration, MonoTime, seconds;
import dagon;
import dagonBackend : DagonBackend, SacScene;
import dlib.image : SuperImage;
import mods;
import nttData : WizardTag, widgModls;
import options : Options;
import renderer : CreatureOverride, RenderInfo;
import sacmap : SacMap;
import sacobject : RenderMode, SacObject;
import saxs : Saxs;
import state;
import std.algorithm : canFind, max, min;

import xmas.caps : ChristmasCaps;
import xmas.cozy : applyCozyWinterAtmosphere, cozyWinterLook;
import xmas.drifts : ChristmasDrifts;
import xmas.frost : applyWinterAtmosphere, winterProtectedModel;
import xmas.hats : dressWizard;
import xmas.lights : ChristmasLights;
import xmas.santa_buta : SantaButaRig;
import xmas.snowfall : WinterSnowfall, snowfallStyles;
import xmas.sorcha : addSorchaFur, paintSorchaOutfit;
import xmas.spindrift : ChristmasSpindrift;
import xmas.weather : ChristmasSnowfall, WinterObjectBackend, WinterTerrainBackend, WinterWidgetBackend;

private alias B=DagonBackend;

shared static this(){ register(new XmasMod); }

final class XmasMod: Mod{
	private SacScene scene;
	private ChristmasSnowfall christmasSnowfall;
	// F9 cycles the falling snow: 0 = classic, then snowfallStyles from light to dense.
	private WinterSnowfall[snowfallStyles.length] winterSnowfalls;
	private int snowfallChoice=0;
	private MonoTime snowfallLabelUntil;
	private ChristmasSpindrift christmasSpindrift;
	private WinterTerrainBackend winterTerrain;
	private WinterObjectBackend winterObjects;
	private WinterWidgetBackend winterWidgets;
	private float winterSeconds;
	private ChristmasDrifts!B christmasDrifts;
	private ChristmasLights!B christmasLights;
	private ChristmasCaps!B christmasCaps;
	private SantaButaRig!B santaButa;
	private int[] santaButaIds;

	override bool enabled(ref const Options options){ return options.localChristmas; }

	override void allocate(SacScene scene){
		this.scene=scene;
		winterTerrain=New!WinterTerrainBackend(scene.assetManager);
		scene.terrainMaterialBackend=winterTerrain;
		scene.shadowMap.tsb.displacementTexture=winterTerrain.displacementTexture;
		scene.shadowMap.tsb.zeroDisplacementTexture=winterTerrain.zeroDisplacementTexture;
		winterObjects=New!WinterObjectBackend(scene.assetManager);
		winterWidgets=New!WinterWidgetBackend(scene.assetManager);
		christmasSnowfall=New!ChristmasSnowfall(scene.assetManager);
		foreach(i,ref snowfall;winterSnowfalls) snowfall=New!WinterSnowfall(scene.assetManager,snowfallStyles[i]);
		christmasSpindrift=New!ChristmasSpindrift(scene.assetManager);
	}

	override void stateChanged(SacScene scene){
		winterSeconds=0;
		christmasLights.hide();
		if(auto state=scene.state){
			applyWinterAtmosphere(scene.environment,state.current.map.tileset);
			applyCozyWinterAtmosphere(scene.environment,state.current.map.tileset,cozyWinterLook());
			christmasLights.cozy=cozyWinterLook().lamps;
		}
	}

	override void update(SacScene scene,Duration dt){
		if(!scene.state) return;
		winterSeconds+=dt.total!"msecs"*0.001f;
		// Ground starts fully covered. Only the local scenery coating grows;
		// terrain height never changes.
		auto settled=min(1.0f,winterSeconds/120.0f);
		winterObjects.coverage=0.70f+0.12f*settled;
		winterWidgets.coverage=winterObjects.coverage;
		christmasLights.update(scene.state.current,scene.info,winterSeconds);
		winterTerrain.setLanterns(christmasLights.snowLanterns());
	}

	// F9 cycles the falling snow, unless the player bound F9 in hotkeys.txt.
	override void control(SacScene scene,Duration dt){
		if(christmasSnowfall&&scene.keyDown[KEY_F9]&&!snowfallKeyBound(scene))
			foreach(_;0..scene.keyDown[KEY_F9]) nextSnowfall();
	}
	private static bool snowfallKeyBound(SacScene scene){
		foreach(ref list;scene.options.hotkeys.hotkeys) foreach(ref hotkey;list) if(hotkey.keycode==KEY_F9) return true;
		return false;
	}
	private void nextSnowfall(){
		snowfallChoice=(snowfallChoice+1)%cast(int)(winterSnowfalls.length+1);
		snowfallLabelUntil=MonoTime.currTime+2.seconds;
	}
	override string statusLabel(SacScene scene){
		if(christmasSnowfall&&MonoTime.currTime<snowfallLabelUntil)
			return snowfallChoice==0?"opad: klasyczny":snowfallStyles[snowfallChoice-1].label;
		return null;
	}

	// The local player's own Santa Buta gets a higher follow camera.
	override void followCamera(SacScene scene,int target){
		if(target!=santaButaWizard()) return;
		scene.camera.floatingHeight*=1.30f;
		scene.camera.zoom=max(scene.camera.zoom,0.32f);
		scene.camera.targetZoom=scene.camera.zoom;
	}

	override void drawShadowCasters(SacScene scene,RenderingContext* rc){
		christmasDrifts.draw(scene.state.current,scene.info,rc);
		christmasCaps.draw(scene.state.current,scene.info,rc);
		christmasLights.drawShadow(scene.state.current,scene.info,rc,winterSeconds);
	}
	override void drawOpaque(SacScene scene,RenderingContext* rc){
		christmasDrifts.draw(scene.state.current,scene.info,rc);
		christmasCaps.draw(scene.state.current,scene.info,rc);
		christmasLights.drawOpaque(scene.state.current,scene.info,rc,winterSeconds);
	}
	override void drawTransparent(SacScene scene,RenderingContext* rc){
		christmasLights.drawGlow(scene.state.current,scene.info,rc,winterSeconds);
		float[16] winterLanterns=christmasLights.snowLanterns();
		if(christmasSpindrift){
			christmasSpindrift.lanterns=winterLanterns;
			christmasSpindrift.draw(scene.state.current.map,rc,winterSeconds,winterTerrain.weatherField,
				scene.terrainMaterialBackend.displacementTexture,scene.gbuffer.positionTexture,scene.width,scene.height);
		}
		if(christmasSnowfall){
			if(snowfallChoice==0){
				christmasSnowfall.lanterns=winterLanterns;
				christmasSnowfall.draw(rc,winterSeconds);
			}else if(auto snowfall=winterSnowfalls[snowfallChoice-1]){
				snowfall.lanterns=winterLanterns;
				snowfall.draw(rc,winterSeconds,scene.gbuffer.positionTexture,scene.width,scene.height);
			}
		}
	}

	// Snow on buildings and widgets.
	override void materialCreated(SacObject!B sobj,GenericMaterial mat){
		if(winterObjects && !sobj.isSaxs && !sobj.strc && !winterProtectedModel(sobj.tag) &&
			(sobj.isBuilding || (scene.options.enableWidgets && (sobj.tag in widgModls))) &&
			mat.backend is scene.defaultMaterialBackend){
			if(sobj.isBuilding) winterObjects.frost.prepare(mat);
			else winterWidgets.frost.prepare(mat);
		}
	}
	override GeometryPassBackend sceneryBackend(){ return winterObjects; }
	override WidgetBackend widgetBackend(){ return winterWidgets; }
	override void terrainTexture(SacMap!B map,int tile,bool scarred){
		if(winterTerrain) winterTerrain.selectGround(map,tile,scarred);
	}
	override void terrainTextureArrays(SacMap!B map){
		if(winterTerrain) winterTerrain.selectGroundArrays(map);
	}

	// Wizard hats and costumes, and Sorcha's outfit with fur cuffs.
	override void modelLoaded(char[4] tag,char[4] model,ref Saxs!B saxs){
		// Sorcha's outfit is painted onto copies of her original textures first
		// (the painter checks for her original 9 parts), then she is dressed.
		bool sorcha=tag==WizardTag.sorcha && model=="terg";
		if(sorcha){
			SuperImage[] images;
			foreach(ref part;saxs.bodyParts) images~=part.texture.image;
			auto painted=paintSorchaOutfit(saxs,images);
			foreach(i,ref part;saxs.bodyParts)
				if(painted[i] !is images[i]) part.texture=B.makeTexture(painted[i],false);
		}
		// Hats and costumes (xmas/hats.d); Sorcha also gets her fur trims.
		if(dressWizard!B(tag,model,saxs) && sorcha)
			addSorchaFur!B(saxs);
	}

	// Santa Buta: every player's Buta rides the sleigh, so all players with the
	// theme see the same thing. Only reads the game state.
	private bool isSantaButa(int id){
		if(!id || !scene.state.current.isValidTarget(id,TargetType.creature)) return false;
		return scene.state.current.movingObjectReadById!(
			(ref objects,index)=>objects.sacObject.nttTag==WizardTag.ambassadorButa,()=>false)(id);
	}
	private int santaButaWizard(){ // the local player's own Buta
		auto controller=scene.controller;
		if(!scene.state || !controller || controller.controlledSlot<0 ||
		    controller.controlledSlot>=scene.state.slots.length) return 0;
		auto id=scene.state.slots[controller.controlledSlot].wizard;
		return isSantaButa(id)?id:0;
	}
	private const(int)[] santaButaWizards(){
		santaButaIds.length=0;santaButaIds.assumeSafeAppend();
		if(!scene.state) return santaButaIds;
		foreach(i;0..scene.state.slots.length){
			auto id=scene.state.slots[i].wizard;
			if(isSantaButa(id) && !santaButaIds.canFind(id)) santaButaIds~=id;
		}
		return santaButaIds;
	}
	override void creatures(bool opaquePass,ObjectState!B state,ref RenderInfo!B info,RenderingContext* rc,
	                        ref CreatureOverride!B[] overrides){
		if(!scene) return;
		foreach(id;santaButaWizards()){
			if(!state.isValidTarget(id,TargetType.creature)) continue;
			state.movingObjectReadById!(prepareSanta,()=>false)(id,this,opaquePass,state,&info,rc,&overrides);
		}
	}
	// On the sleigh the mod draws Buta itself; otherwise Buta wears the costume.
	static bool prepareSanta(T)(ref T objects,int index,XmasMod self,bool opaquePass,ObjectState!B state,
		RenderInfo!B* info,RenderingContext* rc,CreatureOverride!B[]* overrides){
		if(!self.santaButa.loadCostume(objects.sacObject)) return false;
		bool mounted=false;
		static if(T.renderMode==RenderMode.opaque){
			if(opaquePass){
				// Another side's Buta follows the same visibility rules as its
				// regular model: hidden in the fog of war, not mounted while stealthed.
				bool otherSide=info.renderSide!=objects.sides[index];
				bool hidden=otherSide&&(
					(state.fogOfWar3d&&!state.positionVisibleToSide(info.renderSide,objects.positions[index])) ||
					!objects.creatureStates[index].mode.isVisibleToOtherSides ||
					objects.creatureStatss[index].effects.stealth);
				if(!hidden && (!rc.shadowMode || !objects.creatureStatss[index].effects.stealth))
					mounted=self.santaButa.drawMounted(objects.sacObject,objects.ids[index],objects.positions[index],
						objects.scales[index],objects.creatureStates[index],objects.animationStates[index],
						objects.frames[index]/updateAnimFactor,objects.creatureStatss[index].effects.immobilized,state,rc);
			}
		}
		CreatureOverride!B change;
		change.id=objects.ids[index];
		change.sacObject=objects.sacObject;
		change.skip=mounted;
		if(!mounted){
			change.meshes=self.santaButa.costumeMeshes;
			change.opaqueMaterials=self.santaButa.costumeMaterials(RenderMode.opaque,false);
			change.transparentMaterials=self.santaButa.costumeMaterials(RenderMode.transparent,false);
			change.shadowMaterials=self.santaButa.costumeMaterials(RenderMode.opaque,true);
		}
		*overrides~=change;
		return true;
	}
}
