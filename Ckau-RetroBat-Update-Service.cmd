@echo off
title Ckau RetroBat Update
chcp 65001 >nul
pushd "%~dp0"

rem ---- SOURCES (edit here) ----
set "CKAU_SYSTEMS_REPO=CkauNui/Ckau-RetroBat-Custom-Systems"
set "CKAU_SYSTEMS_BRANCH=main"
set "CKAU_THEME_REPO=CkauNui/ckau-book"
set "CKAU_THEME_BRANCH=master"
set "CKAU_4K_REPO=CkauNui/ckau-book-addons-Colorful-4K-Images"
set "CKAU_4K_BRANCH=main"
set "CKAU_VIDEO_REPO=CkauNui/ckau-book-addons-Colorful-Video"
set "CKAU_VIDEO_BRANCH=main"
rem -----------------------------
if not defined CKAU_RAW set "CKAU_RAW=https://raw.githubusercontent.com/CkauNui/Ckau-RetroBat-Update/main"

if not exist Scripts mkdir Scripts
call :get Scripts/Add-CkauService.ps1 Scripts\Add-CkauService.ps1 || goto fail
call :get Scripts/Sync-Ckau.ps1 Scripts\Sync-Ckau.ps1 || goto fail
call :get files/ckau-retrobat-update.menu ckau-retrobat-update.menu || goto fail
call :get files/ckau-retrobat-update-logo.png ckau-retrobat-update-logo.png || goto fail
call :get files/ckau-retrobat-update-fanart.jpg ckau-retrobat-update-fanart.jpg || goto fail

call :get files/ckau-retrobat-update.keys ckau-retrobat-update.keys

rem ---- 1. RetroBat menu entry ----
powershell -NoProfile -ExecutionPolicy Bypass -File "Scripts\Add-CkauService.ps1"

rem ---- 2. Menu and synchronization ----
powershell -NoProfile -ExecutionPolicy Bypass -File "Scripts\Sync-Ckau.ps1"

rem ---- future sections (BIOS, settings) go here ----

timeout /t 15
exit

:get
curl %CURL_OPTS% -f -s -S -L -o "%~2.new" "%CKAU_RAW%/%~1"
if errorlevel 1 exit /b 1
move /y "%~2.new" "%~2" >nul
exit /b 0

:fail
echo Не удалось скачать файл. Обновление не запущено.
timeout /t 15
exit
