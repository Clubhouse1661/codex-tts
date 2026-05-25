Set shell = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
scriptDir = fso.GetParentFolderName(WScript.ScriptFullName)
guiScript = fso.BuildPath(scriptDir, "tts_routes_gui.ps1")
shell.Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File """ & guiScript & """", 0, False
