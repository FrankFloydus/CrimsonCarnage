#include "Api.h"
#include "World.h"
#include "navigation/NavigationMesh.h"
#include "crimson-renderer/Environment.h"
#include "vs_imgui.h"
#include "fs_imgui.h"
#include <set>
#include <lodepng.h>

namespace dread {
struct Game {
    World world;
    Renderer renderer;
    bgfx::ProgramHandle program=BGFX_INVALID_HANDLE;
    bgfx::UniformHandle sampler=BGFX_INVALID_HANDLE;
    bgfx::VertexLayout layout;
    unsigned width=0,height=0;
    float accumulator=0,cloud=0,fog=0,wet=0,snow=0;
    bool jump=false,first=true;
    std::set<unsigned> prepared;
    std::vector<bgfx::TextureHandle> albedos;
    float basisAge=1,weatherTime=0;
    Vec3 sampledSun{};
    static shared::NativeContext context(void *window) {
        shared::NativeContext c;
        c.native_window=window;
        auto services=std::make_shared<ForwardServices>();
        services->prepare_environment=prepareEnvironmentCpu;
        c.forward_services=services;
        return c;
    }
    Game(void *window,const wchar_t *path) : world(path),renderer(context(window)) {
        renderer.setGridVisible(false);
        PreparedEnvironment env;
        env.settings={2,8,8,16,16,32};
        env.key=1;
        env.data=ibl::bake({4,2,std::vector<Vec3>(8,Vec3{.18f,.21f,.25f})},env.settings);
        if(!renderer.publishEnvironment(env)) throw std::runtime_error(renderer.environmentStatus());
        layout.begin().add(bgfx::Attrib::Position,2,bgfx::AttribType::Float)
            .add(bgfx::Attrib::TexCoord0,2,bgfx::AttribType::Float)
            .add(bgfx::Attrib::Color0,4,bgfx::AttribType::Uint8,true).end();
        program=bgfx::createProgram(bgfx::createShader(bgfx::copy(cc_vs_imgui,sizeof cc_vs_imgui)),
            bgfx::createShader(bgfx::copy(cc_fs_imgui,sizeof cc_fs_imgui)),true);
        sampler=bgfx::createUniform("s_texture",bgfx::UniformType::Sampler);
        for(auto &data:world.materials) {
            bgfx::TextureHandle handle=BGFX_INVALID_HANDLE;
            if(!data.pixels.empty()) {
                handle=bgfx::createTexture2D(uint16_t(data.width),uint16_t(data.height),true,1,
                    bgfx::TextureFormat::RGBA8,BGFX_TEXTURE_SRGB|BGFX_SAMPLER_MIN_ANISOTROPIC,
                    bgfx::copy(data.pixels.data(),uint32_t(data.pixels.size())));
                if(!bgfx::isValid(handle)) throw std::runtime_error("Albedo upload failed");
                std::vector<uint8_t>().swap(data.pixels);
            }
            albedos.push_back(handle);
        }
    }
    ~Game() {
        for(auto handle:albedos) if(bgfx::isValid(handle)) bgfx::destroy(handle);
        if(bgfx::isValid(sampler)) bgfx::destroy(sampler);
        if(bgfx::isValid(program)) bgfx::destroy(program);
    }
    void present() {
        struct Vertex {float x,y,u,v; uint32_t color=0xffffffff;};
        const Vertex quad[]={{-1,1,0,0},{1,1,1,0},{1,-1,1,1},{-1,1,0,0},{1,-1,1,1},{-1,-1,0,1}};
        bgfx::TransientVertexBuffer buffer;
        if(bgfx::getAvailTransientVertexBuffer(6,layout)<6) throw std::runtime_error("No presentation buffer");
        bgfx::allocTransientVertexBuffer(&buffer,6,layout);
        memcpy(buffer.data,quad,sizeof quad);
        constexpr uint16_t view=511;
        bgfx::setViewRect(view,0,0,uint16_t(width),uint16_t(height));
        bgfx::setViewTransform(view,nullptr,nullptr);
        bgfx::setVertexBuffer(0,&buffer);
        bgfx::setTexture(0,sampler,renderer.gameViewportTexture());
        bgfx::setState(BGFX_STATE_WRITE_RGB|BGFX_STATE_WRITE_A);
        bgfx::submit(view,program);
        (void)renderer.advance_frame();
    }
    DreadState step(const DreadInput &i) {
        if(i.width!=width || i.height!=height) {
            width=i.width;
            height=i.height;
            renderer.resize(width,height);
            renderer.resizeGameViewport(width,height);
        }
        float dt=std::clamp(i.seconds,0.f,.1f);
        accumulator+=dt;
        jump|=i.jump!=0;
        float sy=std::sin(i.yaw),cy=std::cos(i.yaw),cp=std::cos(i.pitch);
        float speed=6.f/std::max(1.f,std::hypot(i.forward,i.right));
        if(i.fly) {
            if(i.focus) world.player={i.focusX,i.focusHeight,i.focusZ};
            world.player[0]+=(sy*i.forward+cy*i.right)*dt*25;
            world.player[2]+=(sy*i.right-cy*i.forward)*dt*25;
            world.player[1]+=i.up*dt*25;
            accumulator=0;
        }
        world.stream(renderer);
        while(accumulator>=1.f/60) {
            world.motor.moveFirstPerson({(sy*i.forward+cy*i.right)*speed,0,(sy*i.right-cy*i.forward)*speed},45,8,12,.35f);
            if(jump) world.motor.jump(1.2f);
            jump=false;
            world.scene.applyRuntimePoses(world.physics.step(world.scene,NoEntity,{},1.f/60));
            world.player=world.motor.position().value_or(world.player);
            accumulator-=1.f/60;
        }
        const float blend=first?1.f:1-std::exp(-dt*.8f);
        first=false;
        cloud=std::lerp(cloud,i.cloud,blend);
        fog=std::lerp(fog,i.fog,blend);
        wet=std::lerp(wet,i.rain,blend);
        snow=std::lerp(snow,i.snow,blend);
        float x=world.player[0], y=world.player[1], z=world.player[2];
        SceneSettings s;
        s.camera.position={x,y+1.65f,z};
        s.camera.target={x+sy*cp,y+1.65f+std::sin(i.pitch),z-cy*cp};
        s.camera.nearPlane=.07f;
        s.camera.farPlane=1600;
        s.camera.fov=75;
        float angle=(i.hour-6)*3.14159265f/12;
        float sun=std::sin(angle),day=std::clamp(sun*4+.15f,0.f,1.f);
        DirectionalLight light;
        light.entityId=1;
        light.direction={-std::cos(angle),-std::abs(sun)*.8f,-std::abs(sun)*.6f};
        light.intensity=(.08f+day*3.f)*(1-.8f*cloud);
        light.castShadows=true;
        light.shadowDistance=90;
        s.proceduralSun={{-light.direction[0],-light.direction[1],-light.direction[2]},light.color,light.intensity,sun>0};
        // Match the fork's 100 ms basis cadence, skipping the hold on cuts over one degree.
        basisAge+=dt;
        if(basisAge>=.1f || math::dot(sampledSun,light.direction)<.999847695f) {
            sampledSun=light.direction;
            basisAge=0;
        }
        light.direction=sampledSun;
        auto &e=s.environment;
        e.source=EnvironmentSource::ProceduralSky;
        e.background.show=true;
        e.intensity=.08f+day*.92f;
        e.fog.enabled=true;
        e.fog.skyAffect=.15f+.6f*cloud;
        s.antiAliasing=AntiAliasing::Smaa;
        e.fog.density=.004f+fog;
        for(int k=0;k<3;k++) {
            e.procedural.skyTop[k]=std::lerp(e.procedural.skyTop[k],.38f,cloud)*(.12f+.88f*day);
            e.procedural.skyHorizon[k]*=(.15f+.85f*day)*(1-.3f*cloud);
            e.fog.color[k]=e.procedural.skyHorizon[k];
        }
        std::vector<RenderModelInstance> instances;
        std::erase_if(prepared,[this](unsigned key){return !world.surfaces.contains(key);});
        for(auto &[key,surface]:world.surfaces) {
            auto &m=surface.mesh->materials[0];
            const auto &source=world.materials.at(surface.material).material;
            if(prepared.insert(key).second) {
                m=source;
                surface.textures[0].handles[0]=albedos.at(surface.material);
                if(!renderer.prepareModel(*surface.mesh)) throw std::runtime_error(renderer.modelStatus());
            }
            m.roughness=source.roughness*(1-wet*.65f);
            Vec4 base=source.baseColor;
            for(int k=0;k<3;k++) m.baseColor[k]=std::lerp(base[k]*(1-.42f*wet),.8f,snow);
            auto &instance=instances.emplace_back();
            instance.entityId=key;
            instance.model.asset=surface.mesh;
            instance.materials=&surface.mesh->materials;
            instance.textures=&surface.textures;
            instance.forceFullDetail=true;
        }
        RenderScene frame{s,{}};
        weatherTime+=dt;
        std::array<RenderParticleMaterial,2> precipitation;
        precipitation[0].baseColor={.49f,.65f,.84f,.28f};
        precipitation[1].baseColor={.88f,.92f,1.f,.82f};
        for(auto &material:precipitation) material.blend=MaterialBlend::Alpha;
        std::vector<RenderParticle> particles;
        auto wrap=[](float v,float period){return v-period*std::floor(v/period);};
        for(unsigned type:{0u,1u}) {
            auto count=unsigned((type?snow:wet)*2500);
            for(unsigned n=0;n<count;n++) {
                float phase=n*1.717f;
                float fall=type?1.4f:14.f;
                auto &p=particles.emplace_back();
                p.materialIndex=type;
                p.size=type?.035f:.019f;
                p.right={cy,0,sy};
                p.position={x-10+wrap(phase+weatherTime*.7f-x,20),
                    y-2+wrap(n*3.129f-weatherTime*fall-y,12),
                    z-10+wrap(n*7.373f-z,20)};
            }
        }
        frame.particles=particles;
        frame.particleMaterials=precipitation;
        frame.sceneMode=true;
        frame.instances=instances;
        frame.shadowInstances=instances;
        frame.shadowWorldId=1;
        frame.shadowResolution=2048;
        frame.directionalLights=std::span(&light,1);
        renderer.advanceStreaming();
        renderer.renderGame(frame);
        if(!renderer.shadowStatus().empty()) throw std::runtime_error(renderer.shadowStatus());
        present();
        return {x,y,z,unsigned(world.surfaces.size()-world.firstTile+2),world.loaded,world.retired,
            unsigned(world.motor.grounded()),renderer.shadowStats().directionalCascades};
    }
};
static std::unique_ptr<Game> game;
template<class F> bool guard(char *error,uint32_t capacity,F action) {
    try { action(); return true; }
    catch(const std::exception &e) { if(capacity) snprintf(error,capacity,"%s",e.what()); }
    catch(...) { if(capacity) snprintf(error,capacity,"Native runtime failure"); }
    return false;
}
}
bool dreadOpen(void *window,const wchar_t *path,char *error,uint32_t capacity) {
    return dread::guard(error,capacity,[&]{
        if(dread::game) throw std::runtime_error("A native session is already running");
        dread::game=std::make_unique<dread::Game>(window,path);
    });
}
bool dreadStep(const DreadInput *input,DreadState *state,char *error,uint32_t capacity) {
    return dread::guard(error,capacity,[&]{
        if(!dread::game) throw std::runtime_error("No native session");
        *state=dread::game->step(*input);
    });
}
void dreadClose() { dread::game.reset(); }
uint32_t dreadPath(float x,float y,float z,float *points,uint32_t capacity,char *error,uint32_t length) {
    using namespace dread;
    uint32_t result=0;
    guard(error,length,[&]{
        if(!game || !points) throw std::runtime_error("No navigation session");
        auto &world=game->world;
        const auto start=world.player;
        Vec3 goal{x,y,z};
        if(!math::finite(goal) || math::length(goal-start)>48) throw std::runtime_error("Destination outside local navigation range");
        NavigationMesh nav;
        NavigationTileInput input;
        input.volume.entity=1;
        input.volume.world=math::translation((start+goal)*.5f);
        input.volume.size={std::abs(start[0]-x)+12,std::abs(start[1]-y)+12,std::abs(start[2]-z)+12};
        input.volume.bake.cellSize=.25f;
        auto bounds=navigationVolumeBounds(input.volume);
        input.minimumY=std::floor(bounds.minimum[1]-1);
        input.maximumY=std::ceil(bounds.maximum[1]+input.agent.height+1);
        nav.configure(input.volume.bake,input.agent);
        const float side=input.volume.bake.cellSize*input.volume.bake.tileSize;
        auto sources=world.physics.staticMeshes();
        for(int j=int(std::floor(bounds.minimum[2]/side));j<std::ceil(bounds.maximum[2]/side);j++)
            for(int i=int(std::floor(bounds.minimum[0]/side));i<std::ceil(bounds.maximum[0]/side);i++) {
                input.tile={i,j};
                input.meshes.clear();
                for(auto &source:sources) {
                    // Exported vertices are in world space. Keep a border for agent erosion.
                    const auto &box=source.mesh->bounds;
                    if(box.maximum[0]<i*side-2 || box.minimum[0]>(i+1)*side+2 ||
                        box.maximum[2]<j*side-2 || box.minimum[2]>(j+1)*side+2) continue;
                    input.meshes.push_back(source);
                }
                input.fingerprint=navigationTileFingerprint(input);
                if(!nav.publish(buildNavigationTile(input),1)) throw std::runtime_error(nav.status());
            }
        nav.finishPublication();
        auto path=nav.findPath(start,goal);
        if(!path || path->corners.size()>capacity) throw std::runtime_error("No local route or insufficient path capacity");
        for(auto &p:path->corners) {
            for(unsigned k=0;k<3;k++) points[result*3+k]=p[k];
            ++result;
        }
    });
    return result;
}
bool dreadCapture(const char *png) {
    using namespace dread;
    if(!game || !game->width) return false;
    uint16_t w=uint16_t(game->width),h=uint16_t(game->height);
    auto texture=bgfx::createTexture2D(w,h,false,1,bgfx::TextureFormat::RGBA8,BGFX_TEXTURE_BLIT_DST|BGFX_TEXTURE_READ_BACK);
    if(!bgfx::isValid(texture)) return false;
    std::vector<uint8_t> pixels(size_t(w)*h*4);
    bgfx::blit(DiagnosticReadbackView,texture,0,0,game->renderer.gameViewportTexture(),0,0,w,h);
    auto ready=bgfx::readTexture(texture,pixels.data());
    bgfx::destroy(texture);
    if(ready==UINT32_MAX) return false;
    while(int32_t(game->renderer.advance_frame()-ready)<0) {}
    return lodepng_encode32_file(png,pixels.data(),w,h)==0;
}
