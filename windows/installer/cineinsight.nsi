; CineInsight (析微影策) Native Windows Installer (NSIS 3 Unicode)
; Per-user installation to $LOCALAPPDATA\Programs\CineInsight — zero UAC required during install.
; Optional Windows Service (`CineInsightDaemon`) is managed on-demand inside the app (explicit UAC).

Unicode true
ManifestDPIAware true
RequestExecutionLevel user
SetCompressor /SOLID lzma

!ifndef APP_VERSION
  !define APP_VERSION "0.1.0"
!endif
!ifndef STAGE_DIR
  !define STAGE_DIR "..\..\dist\stage"
!endif
!ifndef ICON_FILE
  !define ICON_FILE "..\..\build\windows\icon.ico"
!endif
!ifndef OUT_FILE
  !define OUT_FILE "..\..\dist\release\CineInsight-${APP_VERSION}-windows-x64-setup.exe"
!endif

!define APP_NAME "析微影策"
!define APP_EN_NAME "CineInsight"
!define APP_PUBLISHER "CineInsight"
!define APP_EXE "CineInsight.exe"
!define DAEMON_EXE "cineinsightd.exe"
!define SERVICE_NAME "CineInsightDaemon"
!define RUN_REG_KEY "Software\Microsoft\Windows\CurrentVersion\Run"
!define UNINSTALL_REG_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\${APP_EN_NAME}"

!include "MUI2.nsh"
!include "FileFunc.nsh"
!include "LogicLib.nsh"

Name "${APP_NAME} (${APP_EN_NAME}) ${APP_VERSION}"
OutFile "${OUT_FILE}"
InstallDir "$LOCALAPPDATA\Programs\${APP_EN_NAME}"
InstallDirRegKey HKCU "${UNINSTALL_REG_KEY}" "InstallLocation"
BrandingText "${APP_NAME} ${APP_VERSION}"
ShowInstDetails show
ShowUninstDetails show

; Version metadata
VIProductVersion "${APP_VERSION}.0"
VIFileVersion "${APP_VERSION}.0"
VIAddVersionKey "ProductName" "${APP_EN_NAME}"
VIAddVersionKey "FileDescription" "${APP_NAME} Windows Native Installer"
VIAddVersionKey "CompanyName" "${APP_PUBLISHER}"
VIAddVersionKey "LegalCopyright" "MIT License"
VIAddVersionKey "ProductVersion" "${APP_VERSION}"
VIAddVersionKey "FileVersion" "${APP_VERSION}"

; Modern UI configuration
!define MUI_ICON "${ICON_FILE}"
!define MUI_UNICON "${ICON_FILE}"
!define MUI_ABORTWARNING
!define MUI_FINISHPAGE_RUN "$INSTDIR\${APP_EXE}"
!define MUI_FINISHPAGE_RUN_TEXT "立即启动 ${APP_NAME}"
!define MUI_FINISHPAGE_SHOWREADME ""
!define MUI_FINISHPAGE_SHOWREADME_NOTCHECKED
!define MUI_FINISHPAGE_SHOWREADME_TEXT "开机自动启动（托盘常驻后台）"
!define MUI_FINISHPAGE_SHOWREADME_FUNCTION EnableAutoStartOnFinish

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "SimpChinese"
!insertmacro MUI_LANGUAGE "English"

Function EnableAutoStartOnFinish
  WriteRegStr HKCU "${RUN_REG_KEY}" "${APP_EN_NAME}" '"$INSTDIR\${APP_EXE}" --minimized'
FunctionEnd

Section "Install" SecMain
  SetShellVarContext current

  ; Gracefully close any running GUI or user-mode daemon before overwriting files.
  nsExec::ExecToLog 'taskkill /IM "${APP_EXE}" /T /F'
  Pop $0
  nsExec::ExecToLog 'taskkill /IM "${DAEMON_EXE}" /T /F'
  Pop $0
  Sleep 500

  SetOutPath "$INSTDIR"
  File /r "${STAGE_DIR}\*.*"

  ; Start Menu & Desktop shortcuts
  CreateDirectory "$SMPROGRAMS\${APP_NAME}"
  CreateShortCut "$SMPROGRAMS\${APP_NAME}\${APP_NAME}.lnk" "$INSTDIR\${APP_EXE}" "" "$INSTDIR\${APP_EXE}" 0
  CreateShortCut "$SMPROGRAMS\${APP_NAME}\卸载 ${APP_NAME}.lnk" "$INSTDIR\Uninstall.exe" "" "$INSTDIR\Uninstall.exe" 0
  CreateShortCut "$DESKTOP\${APP_NAME}.lnk" "$INSTDIR\${APP_EXE}" "" "$INSTDIR\${APP_EXE}" 0

  ; Write uninstaller and Add/Remove Programs metadata (HKCU)
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  ${GetSize} "$INSTDIR" "/S=0K" $0 $1 $2
  IntFmt $0 "0x%08X" $0

  WriteRegStr HKCU "${UNINSTALL_REG_KEY}" "DisplayName" "${APP_NAME} (${APP_EN_NAME})"
  WriteRegStr HKCU "${UNINSTALL_REG_KEY}" "DisplayVersion" "${APP_VERSION}"
  WriteRegStr HKCU "${UNINSTALL_REG_KEY}" "Publisher" "${APP_PUBLISHER}"
  WriteRegStr HKCU "${UNINSTALL_REG_KEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${UNINSTALL_REG_KEY}" "DisplayIcon" "$INSTDIR\${APP_EXE},0"
  WriteRegStr HKCU "${UNINSTALL_REG_KEY}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegStr HKCU "${UNINSTALL_REG_KEY}" "QuietUninstallString" '"$INSTDIR\Uninstall.exe" /S'
  WriteRegDWORD HKCU "${UNINSTALL_REG_KEY}" "NoModify" 1
  WriteRegDWORD HKCU "${UNINSTALL_REG_KEY}" "NoRepair" 1
  WriteRegDWORD HKCU "${UNINSTALL_REG_KEY}" "EstimatedSize" $0
SectionEnd

Section "Uninstall"
  SetShellVarContext current

  ; Stop running GUI and user-mode daemon.
  nsExec::ExecToLog 'taskkill /IM "${APP_EXE}" /T /F'
  Pop $0
  nsExec::ExecToLog 'taskkill /IM "${DAEMON_EXE}" /T /F'
  Pop $0

  ; Check whether optional Windows Service (`CineInsightDaemon`) is installed.
  nsExec::Exec 'sc query "${SERVICE_NAME}"'
  Pop $0
  ${If} $0 == 0
    MessageBox MB_YESNO|MB_ICONQUESTION \
      "检测到已安装后台 Windows 服务 (${SERVICE_NAME})。$\r$\n是否在卸载前通过管理员权限停止并移除该服务？" \
      /SD IDNO IDNO SkipServiceUninstall
      ExecShellWait "runas" "$INSTDIR\${DAEMON_EXE}" "service uninstall" SW_HIDE
    SkipServiceUninstall:
  ${EndIf}

  Sleep 400

  ; Remove login auto-start entry and shortcuts
  DeleteRegValue HKCU "${RUN_REG_KEY}" "${APP_EN_NAME}"
  Delete "$DESKTOP\${APP_NAME}.lnk"
  Delete "$SMPROGRAMS\${APP_NAME}\${APP_NAME}.lnk"
  Delete "$SMPROGRAMS\${APP_NAME}\卸载 ${APP_NAME}.lnk"
  RMDir "$SMPROGRAMS\${APP_NAME}"

  ; Remove installed binaries (user library DB in %USERPROFILE%\.CineInsight is preserved!)
  RMDir /r "$INSTDIR"
  DeleteRegKey HKCU "${UNINSTALL_REG_KEY}"
SectionEnd
