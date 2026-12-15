Option Explicit

Dim shell, fs, script, command, argument
Set shell = CreateObject("WScript.Shell")
Set fs = CreateObject("Scripting.FileSystemObject")
script = fs.BuildPath(fs.GetParentFolderName(WScript.ScriptFullName), "Control.ps1")
command = "powershell.exe -NoLogo -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File " & Quote(script)
For Each argument In WScript.Arguments
    command = command & " " & Quote(argument)
Next
shell.Run command, 0, False

Function Quote(value)
    If InStr(value, Chr(34)) > 0 Then
        Err.Raise 5, "FX Analyzer", "A launch argument contains a quotation mark."
    End If
    Quote = Chr(34) & value & Chr(34)
End Function
