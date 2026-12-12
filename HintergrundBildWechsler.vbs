Option Explicit
Dim fso, shell, baseFolder, scriptPath, sysRoot, psPath, command
Set fso = CreateObject("Scripting.FileSystemObject")
Set shell = CreateObject("WScript.Shell")
baseFolder = fso.GetParentFolderName(WScript.ScriptFullName)
scriptPath = fso.BuildPath(baseFolder, "HintergrundBildWechsler.ps1")

sysRoot = shell.ExpandEnvironmentStrings("%SystemRoot%")
psPath = fso.BuildPath(sysRoot, "Sysnative\WindowsPowerShell\v1.0\powershell.exe")
If Not fso.FileExists(psPath) Then
    psPath = fso.BuildPath(sysRoot, "System32\WindowsPowerShell\v1.0\powershell.exe")
End If

command = """" & psPath & """ -NoProfile -Sta -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & scriptPath & """"
shell.Run command, 0, False
