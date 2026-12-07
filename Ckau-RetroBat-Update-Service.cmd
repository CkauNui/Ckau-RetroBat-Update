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
rem ---- extra files (zip on Google Drive, folders bios / emulators / roms), empty = menu item is hidden ----
set "CKAU_PACK_URL=https://drive.google.com/file/d/1LtIp9HS5ETZ-x9EOB32EL8TEIux4mnIm/view?usp=sharing"
rem patterns of files that must never be copied, separated by ;  (example: set "CKAU_PACK_EXCLUDE=readme*.txt;*.jpg")
set "CKAU_PACK_EXCLUDE=info-bios-*.txt;MINI CAKE TV*.jpg"
rem set "CKAU_PACK_OVERWRITE=1" replaces files that differ even if they were changed by the user
rem -----------------------------
if not defined CKAU_RAW set "CKAU_RAW=https://raw.githubusercontent.com/CkauNui/Ckau-RetroBat-Update/main"

if not exist Scripts mkdir Scripts
call :get Scripts/Add-CkauService.ps1 Scripts\Add-CkauService.ps1 || goto fail
call :get Scripts/Sync-Ckau.ps1 Scripts\Sync-Ckau.ps1 || goto fail
call :get files/ckau-retrobat-update.menu ckau-retrobat-update.menu || goto fail
call :get files/ckau-retrobat-update-logo.png ckau-retrobat-update-logo.png || goto fail
call :get files/ckau-retrobat-update-fanart.jpg ckau-retrobat-update-fanart.jpg || goto fail

rem ---- 1. RetroBat menu entry ----
powershell -NoProfile -ExecutionPolicy Bypass -File "Scripts\Add-CkauService.ps1"

rem ---- 2. Menu and synchronization ----
powershell -NoProfile -ExecutionPolicy Bypass -File "Scripts\Sync-Ckau.ps1"

rem ---- future sections (BIOS, settings) go here ----

exit

:get
curl %CURL_OPTS% -f -s -S -L -o "%~2.new" "%CKAU_RAW%/%~1?t=%RANDOM%%RANDOM%"
if errorlevel 1 exit /b 1
move /y "%~2.new" "%~2" >nul
exit /b 0

:fail
echo Не удалось скачать файл. Обновление не запущено.
timeout /t 15
exit
