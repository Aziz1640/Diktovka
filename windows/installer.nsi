Unicode true
RequestExecutionLevel user
SetCompressor /SOLID lzma

!include "MUI2.nsh"
!include "x64.nsh"
!include "WinVer.nsh"
!include "LogicLib.nsh"
!include "WinMessages.nsh"

Name "Diktovka"
!define MUI_ICON "${APP_DIR}\Diktovka.ico"
!define MUI_UNICON "${APP_DIR}\Diktovka.ico"
OutFile "${OUTPUT}"
InstallDir "$LOCALAPPDATA\Programs\Diktovka"
InstallDirRegKey HKCU "Software\TinyASR\Diktovka" "InstallDir"
BrandingText "Diktovka 2.0"
VIProductVersion "2.0.0.0"
VIAddVersionKey "ProductName" "Diktovka"
VIAddVersionKey "FileDescription" "Diktovka offline dictation installer"
VIAddVersionKey "FileVersion" "2.0.0.0"
VIAddVersionKey "LegalCopyright" "Diktovka contributors, GPL-3.0-or-later"

!define MUI_FINISHPAGE_RUN "$INSTDIR\Diktovka.exe"
!define MUI_FINISHPAGE_RUN_TEXT "Start Diktovka"
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

Function .onInit
    ${IfNot} ${RunningX64}
    ${OrIfNot} ${AtLeastWin10}
        MessageBox MB_OK|MB_ICONSTOP "Diktovka requires 64-bit Windows 10 or later."
        Abort
    ${EndIf}
FunctionEnd

Section "Diktovka"
    Call CloseDiktovka
    SetOutPath "$INSTDIR"
    File "${APP_DIR}\Diktovka.exe"
!ifdef DIKTOVKA_UPDATES
    File "${APP_DIR}\WinSparkle.dll"
    File "${APP_DIR}\LICENSE-WinSparkle.txt"
    File "${APP_DIR}\LICENSE-WinSparkle-Expat.txt"
!endif
    File "${APP_DIR}\LICENSE-TinyASR.txt"
    SetOutPath "$INSTDIR\models"
    File "${APP_DIR}\models\uz.tzf"
    File "${APP_DIR}\models\en-ru-uk.tzf"
    File "${APP_DIR}\models\silero_vad.onnx"
    SetOutPath "$INSTDIR"
    WriteUninstaller "$INSTDIR\Uninstall.exe"
    CreateShortcut "$SMPROGRAMS\Diktovka.lnk" "$INSTDIR\Diktovka.exe"

    WriteRegStr HKCU "Software\TinyASR\Diktovka" "InstallDir" "$INSTDIR"
    WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\Diktovka" "DisplayName" "Diktovka"
    WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\Diktovka" "DisplayVersion" "2.0"
    WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\Diktovka" "InstallLocation" "$INSTDIR"
    WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\Diktovka" "UninstallString" '"$INSTDIR\Uninstall.exe"'
    WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\Diktovka" "NoModify" 1
    WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\Diktovka" "NoRepair" 1
SectionEnd

!macro DefineCloseDiktovka Prefix
Function ${Prefix}CloseDiktovka
    FindWindow $0 "TinyASR.Diktovka.Tray"
    ${If} $0 != 0
        SendMessage $0 ${WM_CLOSE} 0 0 /TIMEOUT=2000
        StrCpy $1 0
        ${Do}
            FindWindow $0 "TinyASR.Diktovka.Tray"
            ${If} $0 == 0
                ${ExitDo}
            ${EndIf}
            Sleep 100
            IntOp $1 $1 + 1
        ${LoopUntil} $1 >= 30
        ${If} $0 != 0
            MessageBox MB_OK|MB_ICONEXCLAMATION "Close Diktovka in the notification area and try again."
            Abort
        ${EndIf}
    ${EndIf}
FunctionEnd
!macroend
!insertmacro DefineCloseDiktovka ""
!insertmacro DefineCloseDiktovka "un."

Section "Uninstall"
    Call un.CloseDiktovka
    Delete "$SMPROGRAMS\Diktovka.lnk"
    Delete "$INSTDIR\models\uz.tzf"
    Delete "$INSTDIR\models\en-ru-uk.tzf"
    Delete "$INSTDIR\models\silero_vad.onnx"
    RMDir "$INSTDIR\models"
    Delete "$INSTDIR\Diktovka.exe"
    Delete "$INSTDIR\WinSparkle.dll"
    Delete "$INSTDIR\LICENSE-WinSparkle.txt"
    Delete "$INSTDIR\LICENSE-WinSparkle-Expat.txt"
    Delete "$INSTDIR\LICENSE-TinyASR.txt"
    Delete "$INSTDIR\Uninstall.exe"
    RMDir "$INSTDIR"
    DeleteRegKey HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\Diktovka"
    DeleteRegKey HKCU "Software\TinyASR\Diktovka"
SectionEnd
