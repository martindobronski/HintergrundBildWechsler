Option Explicit
Dim fso, shell, baseFolder, scriptPath, command
Set fso = CreateObject("Scripting.FileSystemObject")
Set shell = CreateObject("WScript.Shell")
baseFolder = fso.GetParentFolderName(WScript.ScriptFullName)
scriptPath = fso.BuildPath(baseFolder, "HintergrundBildWechsler.ps1")
command = "powershell.exe -NoProfile -Sta -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & scriptPath & """"
shell.Run command, 0, False
