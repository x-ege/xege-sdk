param([int]$TargetPid,[int]$RunnerPid,[int]$VirtualKey)
$ErrorActionPreference='Stop'
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class OwnedConsoleKey {
 [DllImport("kernel32.dll")] static extern bool FreeConsole();
 [DllImport("kernel32.dll")] static extern bool AttachConsole(uint pid);
 [DllImport("kernel32.dll")] static extern uint GetConsoleProcessList(uint[] p,uint count);
 [DllImport("kernel32.dll",CharSet=CharSet.Unicode)] static extern IntPtr CreateFile(string name,uint access,uint share,IntPtr security,uint disposition,uint flags,IntPtr template);
 [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
 [DllImport("kernel32.dll",CharSet=CharSet.Unicode)] static extern bool WriteConsoleInput(IntPtr h,Input[] data,uint count,out uint written);
 [StructLayout(LayoutKind.Explicit,Size=20,CharSet=CharSet.Unicode)] public struct Input {
  [FieldOffset(0)]public ushort type;
  [FieldOffset(4)]public int down;
  [FieldOffset(8)]public ushort repeat;
  [FieldOffset(10)]public ushort key;
  [FieldOffset(12)]public ushort scan;
  [FieldOffset(14)]public ushort ch;
  [FieldOffset(16)]public uint state;
 }
 public static bool Send(int pid,int runner,int vk) {
  FreeConsole();
  if(!AttachConsole((uint)pid))return false;
  try{
   uint[] list=new uint[32];
   uint n=GetConsoleProcessList(list,(uint)list.Length);
   if(n==0||n>list.Length)return false;
   bool target=false;
   for(int i=0;i<n;i++){if(list[i]==(uint)runner)return false;if(list[i]==(uint)pid)target=true;}
   if(!target)return false;
   IntPtr h=CreateFile("CONIN$",0x40000000,3,IntPtr.Zero,3,0,IntPtr.Zero);
   if(h==new IntPtr(-1))return false;
   try{
    var events=new[]{new Input{type=1,down=1,repeat=1,key=(ushort)vk,ch=(ushort)vk},new Input{type=1,down=0,repeat=1,key=(ushort)vk,ch=(ushort)vk}};
    uint count;return WriteConsoleInput(h,events,2,out count)&&count==2;
   }finally{CloseHandle(h);}
  }finally{FreeConsole();}
 }
}
'@
if(![OwnedConsoleKey]::Send($TargetPid,$RunnerPid,$VirtualKey)){exit 1}
exit 0
