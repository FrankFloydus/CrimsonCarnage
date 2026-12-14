#include "Api.h"
#include <windows.h>
#include <shellapi.h>
#include <filesystem>
#include <chrono>
#include <algorithm>
#include <string>

namespace {
DreadInput input{1280,720,0,0,0,0,0,11};
bool looking=false;
POINT center(HWND window) {
    RECT area{};
    GetClientRect(window,&area);
    POINT p{area.right/2,area.bottom/2};
    ClientToScreen(window,&p);
    return p;
}
void releaseLook() {
    if(looking) {
        looking=false;
        ReleaseCapture();
        ShowCursor(TRUE);
    }
}
LRESULT CALLBACK handle(HWND window,UINT message,WPARAM key,LPARAM data) {
    switch(message) {
        case WM_CLOSE: PostQuitMessage(0);return 0;
        case WM_KILLFOCUS: input.jump=0;releaseLook();return 0;
        case WM_LBUTTONDOWN: {
            if(!looking) {
                looking=true;
                SetCapture(window);
                ShowCursor(FALSE);
                auto p=center(window);
                SetCursorPos(p.x,p.y);
            }
            return 0;
        }
        case WM_KEYDOWN:
            if(data&(1L<<30)) return 0;
            if(key==VK_ESCAPE) {if(looking) releaseLook();else PostQuitMessage(0);}
            if(key==VK_SPACE) input.jump=1;
            return 0;
    }
    return DefWindowProcW(window,message,key,data);
}
}
int WINAPI wWinMain(HINSTANCE instance,HINSTANCE,PWSTR,int) {
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    int argc=0;
    auto args=CommandLineToArgvW(GetCommandLineW(),&argc);
    auto world=std::filesystem::path(args[0]).parent_path()/L"test.dworld";
    if(argc>1) world=args[1];
    const bool check=argc==3 && std::wstring(args[2])==L"--check";
    LocalFree(args);
    WNDCLASSW cls{};
    cls.hInstance=instance;
    cls.lpszClassName=L"DreadPlayer";
    cls.lpfnWndProc=handle;
    cls.hCursor=LoadCursorW(nullptr,MAKEINTRESOURCEW(32512));
    if(!RegisterClassW(&cls)) return 1;
    auto window=CreateWindowW(cls.lpszClassName,L"Dread Origin",WS_OVERLAPPEDWINDOW,
        CW_USEDEFAULT,CW_USEDEFAULT,1280,720,nullptr,nullptr,instance,nullptr);
    if(!window) return 2;
    char error[1024]{};
    if(!dreadOpen(window,world.c_str(),error,sizeof error)) {
        if(!check) MessageBoxA(window,error,"Dread Origin",MB_ICONERROR);
        return 3;
    }
    if(!check) ShowWindow(window,SW_SHOW);
    using Clock=std::chrono::steady_clock;
    auto last=Clock::now();
    DreadState result{};
    int frames=0,status=0;
    for(;;) {
        MSG msg{};
        while(PeekMessageW(&msg,nullptr,0,0,PM_REMOVE)) {
            if(msg.message==WM_QUIT) goto finish;
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        if(!check && (GetForegroundWindow()!=window || IsIconic(window))) {
            WaitMessage();
            last=Clock::now();
            continue;
        }
        RECT rect{};
        GetClientRect(window,&rect);
        input.width=std::max(1L,rect.right);
        input.height=std::max(1L,rect.bottom);
        auto now=Clock::now();
        input.seconds=check?1.f/60:std::chrono::duration<float>(now-last).count();
        last=now;
        if(!check) {
            auto down=[](int key){return int((GetAsyncKeyState(key)&0x8000)!=0);};
            input.forward=float(down('W')-down('S'));
            input.right=float(down('D')-down('A'));
            if(looking) {
                auto p=center(window);
                POINT mouse{};
                GetCursorPos(&mouse);
                input.yaw+=(mouse.x-p.x)*.0025f;
                input.pitch=std::clamp(input.pitch-(mouse.y-p.y)*.0025f,-1.54f,1.54f);
                SetCursorPos(p.x,p.y);
            }
        }
        if(!dreadStep(&input,&result,error,sizeof error)) {
            releaseLook();
            if(!check) MessageBoxA(window,error,"Dread Origin",MB_ICONERROR);
            status=4;
            break;
        }
        input.jump=0;
        if(check && ++frames==45) {status=result.tiles && result.grounded?0:5;break;}
    }
finish:
    releaseLook();
    dreadClose();
    DestroyWindow(window);
    return status;
}
