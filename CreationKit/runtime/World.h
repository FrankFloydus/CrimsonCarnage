#pragma once
#include "scene/SceneComponents.h"
#include "physics/CharacterMotor.h"
#include "crimson-renderer/Renderer.h"
#include "crimson-renderer/RenderFrame.h"
#include <fstream>
#include <filesystem>
#include <map>
#include <cmath>

namespace dread {
using namespace crimson;
struct Reader {
    std::ifstream file;
    explicit Reader(const wchar_t *path) : file(std::filesystem::path(path),std::ios::binary) {
        file.exceptions(std::ios::badbit | std::ios::failbit);
    }
    template<class T> T get() {
        T result;
        file.read(reinterpret_cast<char*>(&result),sizeof(T));
        return result;
    }
    unsigned count(unsigned limit) {
        auto n=get<uint32_t>();
        if(!n || n>limit) throw std::runtime_error("Invalid world dimensions");
        return n;
    }
    float scalar() {
        float x=get<float>();
        if(!std::isfinite(x)) throw std::runtime_error("Invalid world coordinate");
        return x;
    }
    Vec3 point() { return {scalar(),scalar(),scalar()}; }
};
struct MaterialData {
    ModelMaterial material;
    unsigned width=0,height=0;
    std::vector<uint8_t> pixels;
    explicit MaterialData(Reader &in) {
        auto rgb=in.point();
        material.baseColor={rgb[0],rgb[1],rgb[2],1};
        material.uvScale=in.point();
        material.roughness=in.scalar();
        material.triplanar=true;
        material.triplanarWorld=true;
        material.doubleSided=true;
        material.metallic=0;
        width=in.get<unsigned>();
        if(!width) return;
        if(width>8192) throw std::runtime_error("Texture too wide");
        height=in.count(8192);
        unsigned required=0;
        for(unsigned w=width,h=height;;w=std::max(1u,w/2),h=std::max(1u,h/2)) {
            required+=4*w*h;
            if(w==1 && h==1) break;
        }
        if(in.get<unsigned>()!=required) throw std::runtime_error("Invalid albedo mip chain");
        pixels.resize(required);
        in.file.read(reinterpret_cast<char*>(pixels.data()),required);
    }
};
struct Field {
    unsigned material;
    Vec3 origin;
    float width,depth;
    int nx,nz;
    std::vector<float> heights;
    explicit Field(Reader &in) : material(in.get<unsigned>()),origin(in.point()), width(in.scalar()),depth(in.scalar()),
            nx(in.count(16385)),nz(in.count(16385)) {
        if(width<=0 || depth<=0 || nx<2 || nz<2 || nx*nz>64000000) throw std::runtime_error("Invalid field");
        heights.reserve(nx*nz);
        for(int i=0;i<nx*nz;i++) heights.push_back(in.scalar());
    }
    Vec3 point(int x,int z) const {
        return {origin[0]+width*x/(nx-1),origin[1]+heights[z*nx+x],origin[2]+depth*z/(nz-1)};
    }
    ModelPrimitive tile(int x,int z,int endX,int endZ) const {
        ModelPrimitive p;
        for(int j=z;j<=endZ;j++) for(int i=x;i<=endX;i++) {
            ModelVertex v;
            v.position=point(i,j);
            auto a=point(std::max(0,i-1),j), b=point(std::min(nx-1,i+1),j);
            auto c=point(i,std::max(0,j-1)), d=point(i,std::min(nz-1,j+1));
            float dx=(a[1]-b[1])/(b[0]-a[0]), dz=(c[1]-d[1])/(d[2]-c[2]);
            float s=1/std::sqrt(1+dx*dx+dz*dz);
            v.normal={dx*s,s,dz*s};
            v.uv0={v.position[0],v.position[2]};
            p.vertices.push_back(v);
            if(i>x && j>z) {
                uint32_t k=uint32_t(p.vertices.size()-1), u=k-(endX-x+1);
                p.indices.insert(p.indices.end(),{u-1,k-1,u,u,k-1,k});
            }
        }
        return p;
    }
};
struct Surface {
    std::shared_ptr<ModelAsset> mesh;
    std::vector<ModelMaterialTextures> textures{1};
    EntityRecord body;
    unsigned material;
    Surface(unsigned id,ModelPrimitive p,unsigned mat) : mesh(std::make_shared<ModelAsset>()),material(mat) {
        mesh->id="world/"+std::to_string(id);
        std::vector<Vec3> positions;
        for(auto &v:p.vertices) {
            positions.push_back(v.position);
            math::include(mesh->bounds,v.position);
            math::include(p.bounds,v.position);
        }
        body.id=id;
        body.name=mesh->id;
        body.collider.emplace();
        body.collider->shape=ColliderShape::Trimesh;
        body.collider->mesh=makeCollisionMesh(std::move(positions),p.indices);
        if(!body.collider->mesh) throw std::runtime_error("Invalid triangle collision");
        mesh->materials.emplace_back();
        mesh->primitives.push_back(std::move(p));
        mesh->draws.push_back({0,{}});
    }
};
struct World {
    std::vector<MaterialData> materials;
    std::vector<Field> fields;
    std::map<unsigned,Surface> surfaces;
    unsigned firstTile=2,loaded=0,retired=0;
    Vec3 player;
    Scene scene;
    PhysicsWorld physics;
    CharacterMotor motor{physics,1};
    explicit World(const wchar_t *path) {
        Reader in(path);
        if(in.get<uint32_t>()!=0x32575244) throw std::runtime_error("Expected DRW2 world");
        player=in.point();
        for(unsigned n=in.count(4096);n;n--) materials.emplace_back(in);
        for(unsigned n=in.count(4096);n;n--) fields.emplace_back(in);
        unsigned objects=in.get<uint32_t>();
        if(objects>100000) throw std::runtime_error("Invalid surface count");
        for(unsigned j=0;j<objects;j++) {
            auto material=in.get<unsigned>();
            ModelPrimitive p;
            unsigned n=in.count(4000000), count=in.count(12000000);
            if(count%3) throw std::runtime_error("Invalid triangles");
            p.vertices.resize(n);
            for(auto &v:p.vertices) v.position=in.point();
            for(auto &v:p.vertices) v.normal=in.point();
            for(unsigned k=0;k<count;k++) {
                auto i=in.get<uint32_t>();
                if(i>=n) throw std::runtime_error("Invalid mesh index");
                p.indices.push_back(i);
            }
            // Godot front faces are clockwise.
            for(unsigned k=0;k<count;k+=3) std::swap(p.indices[k+1],p.indices[k+2]);
            surfaces.try_emplace(firstTile,firstTile,std::move(p),material);
            firstTile++;
        }
    }
    void stream(Renderer &renderer) {
        unsigned id=firstTile;
        bool changed=false;
        for(auto &f:fields) for(int z=0;z<f.nz-1;z+=128) for(int x=0;x<f.nx-1;x+=128,id++) {
            int ex=std::min(f.nx-1,x+128),ez=std::min(f.nz-1,z+128);
            auto a=f.point(x,z), b=f.point(ex,ez);
            float distance=std::hypot(player[0]-std::clamp(player[0],a[0],b[0]),player[2]-std::clamp(player[2],a[2],b[2]));
            auto found=surfaces.find(id);
            if(found==surfaces.end() && distance<112) {
                surfaces.try_emplace(id,id,f.tile(x,z,ex,ez),f.material);
                ++loaded;
                changed=true;
            } else if(found!=surfaces.end() && distance>132) {
                renderer.evictModel(found->second.mesh->id);
                surfaces.erase(found);
                ++retired;
                changed=true;
            }
        }
        if(!changed) return;
        EntityRecord actor;
        actor.id=1;
        actor.name="Player";
        actor.actor.emplace();
        actor.controller.emplace();
        actor.movement.emplace();
        actor.local=math::translation(player);
        if(auto current=scene.find(1)) actor.local=current->local;
        std::vector<EntityRecord> records{actor};
        for(auto &[key,s]:surfaces) records.push_back(s.body);
        scene.apply(records,{});
        physics.reconcile(scene);
    }
};
}
