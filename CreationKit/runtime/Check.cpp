#include "Api.h"
#include <windows.h>
#include <cstdio>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <vector>
int wmain(int argc,wchar_t **argv) {
    if(argc!=2) return 1;
    HWND hwnd=CreateWindowW(L"STATIC",L"Dread native check",WS_POPUP,0,0,640,360,nullptr,nullptr,nullptr,nullptr);
    char error[1024]{};
    if(!hwnd || !dreadOpen(hwnd,argv[1],error,sizeof error)) { puts(error);return 2; }
    DreadInput i{640,360,1.f/15,0,0,0,-.25f,11};
    DreadState s{};
    bool grounded=false,jumped=false;
    bool crossed=false;
    for(int t=0;t<570;t++) {
        i.jump=t==12;
        i.right=t>290?-1.f:t>20?1.f:0.f;
        if(t==40) {i.cloud=.85f;i.fog=.01f;i.rain=.8f;}
        if(!dreadStep(&i,&s,error,sizeof error)) {puts(error);dreadClose();return 3;}
        if(t==10 || t==290 || t==569) {
            float route[384];
            auto n=dreadPath(s.x+10,s.y,s.z,route,128,error,sizeof error);
            printf("route corners %u %s\n",n,error);
            if(!n || std::abs(route[3*(n-1)]-s.x-10)>.1f) {dreadClose();return 6;}
        }
        if(t==10) grounded=s.grounded;
        if(t==18) jumped=!s.grounded;
        if(t==290) crossed=s.x>20 && s.grounded && s.retired;
        if(t==10 || t==90 || t==290) {
            i.yaw=3.72f;
            i.pitch=.16f;
            i.right=0;
            if(!dreadStep(&i,&s,error,sizeof error) || !dreadCapture(t==10?"clear.png":t==90?"rain.png":"crossed.png")) {
                dreadClose();return 5;
            }
            if(t==10) {
                i.seconds=0;
                for(int k=0;k<8;k++) if(!dreadStep(&i,&s,error,sizeof error)) {dreadClose();return 7;}
                if(!dreadCapture("still.png")) {dreadClose();return 8;}
                auto bytes=[](const char *name) {
                    std::ifstream in(name,std::ios::binary);
                    return std::vector<char>(std::istreambuf_iterator<char>(in),{});
                };
                if(bytes("clear.png")!=bytes("still.png")) {puts("Stationary image changed");dreadClose();return 9;}
                i.seconds=1.f/15;
            }
            i.yaw=0;
            i.pitch=-.25f;
        }
        if(t%70==0 || t==569) {
            printf("%d xyz %.2f %.2f %.2f tiles %u loaded %u retired %u grounded %u shadows %u\n",t,s.x,s.y,s.z,s.tiles,s.loaded,s.retired,s.grounded,s.shadowMaps);
            fflush(stdout);
        }
    }
    dreadClose();
    DestroyWindow(hwnd);
    return grounded && jumped && crossed && s.grounded && s.x<-45 && s.shadowMaps && s.loaded>s.tiles ? 0 : 4;
}
