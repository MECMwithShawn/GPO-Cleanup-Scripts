<# Lists what your GPOs do to one computer, before you clean them up. It changes no GPO, link or computer.
   It backs up every GPO into -Out and writes four lists there:
     gpos.csv      every GPO: in use, dead or check, and why
     overlaps.csv  every setting that more than one GPO sets on this computer, and which one wins
     settings.csv  what this computer gets today, one row per setting. Fill in NewGpo for New-CleanGpo.ps1
     by-hand.csv   everything this script can't move: preferences, scripts, software and other parts
   -Hide leaves GPOs out of the lists by name, for example 'Lab - *'. They still count when the winner is worked out.
   Run it on a computer with the Group Policy console, with an account that can read every GPO. Windows PowerShell 5.1.
   Not covered: WMI filters are named but not tested, item-level targeting and loopback are only pointed out, and local policy isn't read. #>
[CmdletBinding()]param([Parameter(Mandatory)][string]$Computer,[Parameter(Mandatory)][string]$Out,[string[]]$Hide)
$ErrorActionPreference='Stop'; Import-Module GroupPolicy
if((Test-Path -LiteralPath $Out) -and @(Get-ChildItem -LiteralPath $Out).Count){ throw "$Out is not empty. Use a new folder" }
New-Item "$Out\backup" -ItemType Directory -Force | Out-Null; $Out=(Resolve-Path -LiteralPath $Out).ProviderPath
$root=[ADSI]'LDAP://RootDSE'; $dn="$($root.defaultNamingContext)"; $config="$($root.configurationNamingContext)"
function Find-Ad([string]$Base,[string]$Filter,[string[]]$Property){ $s=New-Object DirectoryServices.DirectorySearcher ([ADSI]"LDAP://$Base"),$Filter,$Property; $s.PageSize=500; $s.SecurityMasks='Dacl'; foreach($r in $s.FindAll()){ $r } }

# ---- read one GPO backup ----
function New-Row($Side,$Kind,$Setting,$Type,$Value){ [pscustomobject]@{Side=$Side;Kind=$Kind;Setting=$Setting;Type="$Type";Value="$Value"} }
function Read-Pol([string]$Path,[string]$Side){
  $b=[IO.File]::ReadAllBytes($Path); if($b.Length -lt 8 -or [Text.Encoding]::ASCII.GetString($b,0,4) -ne 'PReg'){ throw "Not a registry.pol file: $Path" }
  $u=[Text.Encoding]::Unicode; $p=8; $hive=if($Side -eq 'User'){'HKCU'}else{'HKLM'}
  while($p -lt $b.Length){
    $p+=2; $s=$p; while([BitConverter]::ToUInt16($b,$p)){$p+=2}; $key=$u.GetString($b,$s,$p-$s); $p+=4
    $s=$p; while([BitConverter]::ToUInt16($b,$p)){$p+=2}; $name=$u.GetString($b,$s,$p-$s); $p+=4
    $t=[BitConverter]::ToUInt32($b,$p); $p+=6; $n=[int][BitConverter]::ToUInt32($b,$p); $p+=6
    $v=switch($t){ 4 {[BitConverter]::ToUInt32($b,$p)} 11 {[BitConverter]::ToUInt64($b,$p)} {$_ -in 1,2} {$u.GetString($b,$p,$n).TrimEnd([char]0)} 7 {$u.GetString($b,$p,$n).TrimEnd([char]0) -replace [char]0,'|'} default { if($n){[BitConverter]::ToString($b,$p,$n)}else{''} } }
    $p+=$n+2; if($name -like '`*`*del.*'){ $name=$name.Substring(6); $v='(delete this value)' }
    New-Row $Side 'Admin template' "$hive\$key\$name" $t $v } }
function Read-Inf([string]$Path){
  $sec=''; foreach($l in [IO.File]::ReadAllLines($Path)){
    if($l -match '^\[(.+)\]'){ $sec=$Matches[1]; continue }; if(-not $l.Trim() -or $sec -in 'Unicode','Version'){ continue }
    $n,$v=$l -split '=',2; $n=$n.Trim(); $v="$v".Trim()
    switch($sec){
      'Registry Values'  { $t,$d=$v -split ',',2; New-Row Computer 'Security option' ($n -replace '^MACHINE','HKLM') $t $(if($t -in '1','2'){$d.Trim('"')}else{$d}) }
      'Privilege Rights' { New-Row Computer 'User right' $n '' ((@($v -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) | Sort-Object) -join ',') }
      'System Access'    { New-Row Computer 'Account policy' $n '' $v.Trim('"') }
      default            { New-Row Computer 'By hand' "Security settings: $sec" '' $l } } } }
function Read-Backup([string]$Folder){
  $base=Join-Path $Folder 'DomainSysvol\GPO'; if(-not(Test-Path -LiteralPath $base)){ return }; $base=(Get-Item -LiteralPath $base).FullName
  foreach($f in Get-ChildItem -LiteralPath $base -Recurse -File -Force){
    $rel=$f.FullName.Substring($base.Length+1); $side=if($rel -like 'User\*'){'User'}else{'Computer'}
    switch -Regex ($rel){
      '^(Machine|User)\\registry\.pol$'  { Read-Pol $f.FullName $side; break }
      '\\SecEdit\\GptTmpl\.inf$'         { Read-Inf $f.FullName; break }
      '\\Audit\\audit\.csv$'             { Import-Csv -LiteralPath $f.FullName | ForEach-Object { if($_.'Subcategory GUID'){ New-Row $side 'Audit policy' "$($_.Subcategory)" $_.'Subcategory GUID' $_.'Setting Value' }else{ New-Row $side 'By hand' "Audit option: $($_.Subcategory)" '' $_.'Setting Value' } }; break }
      '\\Preferences\\Registry\\Registry\.xml$' {
        $x=New-Object Xml.XmlDocument; $x.XmlResolver=$null; $x.Load($f.FullName)
        foreach($r in $x.SelectNodes('//Registry')){ $q=$r.SelectSingleNode('Properties'); $off=$false; $aim=$false; for($a=$r;$a -is [Xml.XmlElement];$a=$a.ParentNode){ if($a.GetAttribute('disabled') -eq '1'){$off=$true}; if($a.SelectSingleNode('Filters')){$aim=$true} }; if($off){ continue }
          $h=$q.hive -replace 'HKEY_LOCAL_MACHINE','HKLM' -replace 'HKEY_CURRENT_USER','HKCU'; $v=$q.value; if($q.type -eq 'REG_DWORD' -and $v){ $v=[Convert]::ToUInt32($v,16) }
          New-Row $side 'Preference' "$h\$($q.key)\$($q.name)" $q.type "$(if($q.action -eq 'D'){'(delete this value)'}else{$v})$(if($aim){' (only for some computers or users)'})" }; break }
      '\\Preferences\\.*\.xml$' {
        $x=New-Object Xml.XmlDocument; $x.XmlResolver=$null; $x.Load($f.FullName); $i=@($x.SelectNodes('//*[Properties]')); $what=$f.BaseName
        if($i.Count){ foreach($r in $i){ New-Row $side 'By hand' "Preference: $what" '' "$($r.GetAttribute('name'))$(if($r.GetAttribute('disabled') -eq '1'){' (switched off)'})" } }else{ New-Row $side 'By hand' "Preference: $what" '' 'in an unknown format' }; break }
      '\\Scripts\\(ps)?scripts\.ini$'    { $when=''; foreach($l in Get-Content -LiteralPath $f.FullName){ if($l -match '^\[(.+)\]'){ $when=$Matches[1] }elseif($l -match '^\d+CmdLine=(.+)$'){ New-Row $side 'By hand' "Script: $when" '' $Matches[1] } }; break }
      '\\Scripts\\'                      { New-Row $side 'By hand' 'File used by a script' '' $rel; break }
      'comment\.cmtx$|^GPT\.INI$|^GPO\.cmt$' { break }
      default                            { New-Row $side 'By hand' 'File this script does not know' '' $rel } } } }

# ---- 1. back up and read every GPO ----
$adGpo=@{}; foreach($r in Find-Ad "CN=Policies,CN=System,$dn" '(objectClass=groupPolicyContainer)' 'name','displayName','gPCMachineExtensionNames','gPCUserExtensionNames','nTSecurityDescriptor'){ $adGpo["$($r.Properties['name'][0])".Trim('{}').ToLowerInvariant()]=$r }
$gpos=@(Get-GPO -All); $seen=@($gpos | ForEach-Object { "$($_.Id)" }); $hidden=@($adGpo.Keys | Where-Object { $_ -notin $seen })
if($hidden.Count){ Write-Warning "$($hidden.Count) GPO(s) can't be read with this account, so this list is not complete: $($hidden -join ', ')" }
$known='35378eac-683f-11d2-a89a-00c04fbbcfa2','827d319e-6eac-11d2-a4ea-00c04f79f83a','f3ccc681-b74c-4060-9f26-cd84525dca2a','42b5faae-6536-11d2-ae5a-0000f87571e3','b087be9d-ed37-454f-af9c-04291e351182','00000000-0000-0000-0000-000000000000'
$rows=@{}
foreach($g in $gpos){
  $b=Backup-GPO -Guid $g.Id -Path "$Out\backup"; $rows["$($g.Id)"]=@(Read-Backup "$Out\backup\{$($b.Id)}")
  # Windows also keeps a list of the parts in each GPO. A part that left nothing readable is named, never skipped
  $p=$adGpo["$($g.Id)"].Properties; [xml]$rep=Get-Content -LiteralPath "$Out\backup\{$($b.Id)}\gpreport.xml" -Raw
  foreach($s in 'Computer','User'){ $a=if($s -eq 'User'){'gpcuserextensionnames'}else{'gpcmachineextensionnames'}; if(-not $p[$a].Count){ continue }
    $new=@([regex]::Matches("$($p[$a][0])",'\[\{([^}]+)\}') | ForEach-Object { $_.Groups[1].Value.ToLowerInvariant() } | Where-Object { $_ -notin $known }); $names=@($rep.GPO.$s.ExtensionData | ForEach-Object { $_.Name })
    if($new.Count -and -not @($rows["$($g.Id)"] | Where-Object { $_.Side -eq $s -and $_.Setting -like 'Preference: *' }).Count){ $rows["$($g.Id)"]+=New-Row $s 'By hand' 'Part this script does not know' '' "$($new -join ', '). The report calls the parts: $($names -join ', ')" } } }

# ---- 2. links: site, domain and OU ----
$links=@{}; $siteLinks=@()
foreach($c in @(Find-Ad $dn '(gPLink=*)' 'distinguishedName','gPLink')+@(Find-Ad "CN=Sites,$config" '(gPLink=*)' 'distinguishedName','gPLink')){
  $where="$($c.Properties['distinguishedname'][0])"; foreach($m in [regex]::Matches("$($c.Properties['gplink'][0])",'(?i)\{([0-9a-f-]+)\}[^;]*;(\d)')){ $id=$m.Groups[1].Value.ToLowerInvariant(); $o=[int]$m.Groups[2].Value
    if(-not $links[$id]){ $links[$id]=@() }; $l=[pscustomobject]@{Where=$where;On=-not($o -band 1);Enforced=[bool]($o -band 2)}; $links[$id]+=$l; if($where -like "*$config" -and $l.On){ $siteLinks+="$($adGpo[$id].Properties['displayname'][0]) on $where" } } }
if($siteLinks.Count){ Write-Warning "GPOs are linked to a site. They aren't in the winner list: $($siteLinks -join '; ')" }

# ---- 3. what this computer gets ----
$pc=@(Find-Ad $dn "(&(objectCategory=computer)(name=$Computer))" 'distinguishedName','objectSid'); if($pc.Count -ne 1){ throw "Computer not found: $Computer" }
$pcDn="$($pc[0].Properties['distinguishedname'][0])"; $ou=$pcDn -replace '^CN=[^,]+,',''; if($ou -notmatch '^(OU|DC)='){ $ou=$dn }
$e=[ADSI]"LDAP://$pcDn"; $e.RefreshCache(@('tokenGroups')); $sids=@($e.Properties['tokenGroups'] | ForEach-Object { (New-Object Security.Principal.SecurityIdentifier $_,0).Value })+(New-Object Security.Principal.SecurityIdentifier $pc[0].Properties['objectsid'][0],0).Value+'S-1-5-11','S-1-1-0','S-1-5-15'
$apply=[guid]'edacfd8f-ffb3-11d1-b41d-00a0c968f939'; $all=[guid]::Empty
function Get-Access([string]$Id){ $d=New-Object DirectoryServices.ActiveDirectorySecurity; $d.SetSecurityDescriptorBinaryForm([byte[]]$adGpo[$Id].Properties['ntsecuritydescriptor'][0]); return @($d.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]) | Where-Object { $_.ActiveDirectoryRights -band [DirectoryServices.ActiveDirectoryRights]::ExtendedRight -and $_.ObjectType -in $apply,$all -and $_.PropagationFlags -notmatch 'InheritOnly' }) }
function Get-Name([string]$Sid){ try{ return ((New-Object Security.Principal.SecurityIdentifier $Sid).Translate([Security.Principal.NTAccount]).Value -replace '^NT AUTHORITY\\','') }catch{ return $Sid } }
$inh=Get-GPInheritance -Target $ou; $active=@(); $skipped=@{}; $rank=0
foreach($l in $inh.InheritedGpoLinks){
  $id="$($l.GpoId)"; $g=$gpos | Where-Object { $_.Id -eq $l.GpoId }; if(-not $l.Enabled -or -not $g -or "$($g.GpoStatus)" -in 'AllSettingsDisabled','ComputerSettingsDisabled'){ continue }
  $a=@(Get-Access $id | Where-Object { $_.IdentityReference.Value -in $sids }); if(@($a | Where-Object { "$($_.AccessControlType)" -eq 'Deny' }).Count){ $skipped[$id]="Denied for $Computer"; continue }; if(-not $a.Count){ $skipped[$id]="$Computer is not in a group that gets it"; continue }
  $rank++; $active+=[pscustomobject]@{Id=$id;Gpo=$g;Enforced=[bool]$l.Enforced;Target="$($l.Target)";Order=$l.Order;Rank=$rank} }
# strongest first. A registry preference is written after the policies, so it beats them on the PC
$cand=@{}; foreach($pass in 'Preference','Policy'){ foreach($a in $active){ foreach($r in $rows[$a.Id] | Where-Object { $_.Side -eq 'Computer' -and $_.Kind -ne 'By hand' -and ($_.Kind -eq 'Preference') -eq ($pass -eq 'Preference') }){ $k=if($r.Kind -eq 'Audit policy'){"audit|$($r.Type)"}else{$r.Setting}; $k=$k.ToLowerInvariant(); if(-not $cand[$k]){ $cand[$k]=@() }; $cand[$k]+=[pscustomobject]@{Row=$r;From=$a} } } }
$overlap=@(); $win=@()
function Get-Short([string]$Setting){ $p=@($Setting -split '\\'); if($p.Count -gt 2){ return $p[-2]+'\'+$p[-1] }; return $Setting }   # only for reading: the last two parts of the path
foreach($k in $cand.Keys | Sort-Object){
  $c=@($cand[$k]); $w=$c[0]; $rest=@($c | Select-Object -Skip 1)
  $win+=[pscustomobject][ordered]@{Name=Get-Short $w.Row.Setting;Kind=$w.Row.Kind;Setting=$w.Row.Setting;Value=$w.Row.Value;Type=$w.Row.Type;FromGpo=$w.From.Gpo.DisplayName;AlsoIn=(@($rest.From.Gpo.DisplayName | Select-Object -Unique) -join '; ');NewGpo=''}
  if($rest.Count){ $n=$rest[0]
    $why=if($w.Row.Kind -eq 'Preference' -and $n.Row.Kind -ne 'Preference'){'Preference, written after the policies'}elseif($w.From.Enforced -and -not $n.From.Enforced){'Enforced'}elseif($w.From.Target -ne $n.From.Target){if($w.From.Enforced){'Enforced higher up'}else{'Linked closer to the computer'}}elseif($w.From.Id -eq $n.From.Id){'Same GPO, check by hand'}else{'Link order'}
    $overlap+=[pscustomobject][ordered]@{Name=Get-Short $w.Row.Setting;Setting=$w.Row.Setting;Result=$(if(@($rest | Where-Object { $_.Row.Value -cne $w.Row.Value }).Count){'Different values'}else{'Same value'});Winner=$w.From.Gpo.DisplayName;WinnerValue=$w.Row.Value;Why=$why;Loses=(@($rest | ForEach-Object { "$($_.From.Gpo.DisplayName)$(if($_.Row.Kind -eq 'Preference'){' (preference)'}) = $($_.Row.Value)" }) -join ' | ');Decision='';Owner=''} } }

# ---- 4. every GPO, dead or alive ----
$userOu=@{}; $list=foreach($g in $gpos | Sort-Object DisplayName){
  $id="$($g.Id)"; $l=@($links[$id] | Where-Object { $_ }); $r=@($rows[$id]); $dead=@(); $check=@(); $cs=@($r | Where-Object Side -eq 'Computer').Count; $us=@($r | Where-Object Side -eq 'User').Count
  if(-not $r.Count){ $dead+='Empty' }; if(-not $l.Count){ $dead+='Not linked' }elseif(-not @($l | Where-Object On).Count){ $dead+='Every link is off' }
  if("$($g.GpoStatus)" -eq 'AllSettingsDisabled'){ $dead+='All settings are off' }elseif("$($g.GpoStatus)" -eq 'ComputerSettingsDisabled' -and $cs -and -not $us){ $dead+='Only computer settings, and those are off' }elseif("$($g.GpoStatus)" -eq 'UserSettingsDisabled' -and $us -and -not $cs){ $dead+='Only user settings, and those are off' }
  $allow=@(Get-Access $id | Where-Object { "$($_.AccessControlType)" -eq 'Allow' } | ForEach-Object { Get-Name $_.IdentityReference.Value } | Select-Object -Unique); $deny=@(Get-Access $id | Where-Object { "$($_.AccessControlType)" -eq 'Deny' } | ForEach-Object { Get-Name $_.IdentityReference.Value } | Select-Object -Unique)
  if(-not $allow.Count){ $dead+='Nobody is allowed to apply it' }
  if($g.WmiFilter){ $check+="WMI filter: $($g.WmiFilter.Name)" }
  if($us -and -not $cs -and -not $dead.Count){ $any=$false; foreach($t in @($l | Where-Object On).Where){ if($t -like "*$config"){ $any=$true }else{ if(-not $userOu.ContainsKey($t)){ $userOu[$t]=[bool]@(Find-Ad $t '(&(objectCategory=person)(objectClass=user))' 'name').Count }; if($userOu[$t]){ $any=$true } } }; if(-not $any){ $check+='Only user settings, but no users live under its links. It does nothing unless loopback is on' } }
  if($skipped[$id]){ $check+=$skipped[$id] }
  [pscustomobject][ordered]@{Gpo=$g.DisplayName;State=$(if($dead.Count){'Dead'}elseif($check.Count){'Check'}else{'In use'});Why=(@($dead+$check) -join '; ');OnThisComputer=$(if($id -in $active.Id){'Yes'}else{'No'});Links=(@($l | ForEach-Object { "$($_.Where)$(if(-not $_.On){' (off)'})$(if($_.Enforced){' (Enforced)'})" }) -join ' | ');WhoGetsIt=($allow -join '; ');NotFor=($deny -join '; ');ComputerSettings=$cs;UserSettings=$us;ByHand=@($r | Where-Object Kind -in 'By hand','Preference').Count;Changed=$g.ModificationTime.ToString('yyyy-MM-dd');Id=$id} }
$hand=@(foreach($g in $gpos | Sort-Object DisplayName){ $rows["$($g.Id)"] | Where-Object { $_.Kind -in 'By hand','Preference' } | ForEach-Object { [pscustomobject][ordered]@{Gpo=$g.DisplayName;OnThisComputer=$(if("$($g.Id)" -in $active.Id){'Yes'}else{'No'});Side=$_.Side;Part=$(if($_.Kind -eq 'Preference'){"Preference: Registry"}else{$_.Setting});Detail=$(if($_.Kind -eq 'Preference'){"$($_.Setting) = $($_.Value)"}else{$_.Value});Done=''} } })
$loop=@($win | Where-Object { $_.Setting -like '*\Windows\System\UserPolicyMode' }); if($loop.Count){ Write-Warning "Loopback is on for $Computer. User settings in these GPOs do apply" }
function Test-Hidden([string]$Name){ return [bool]@($Hide | Where-Object { $_ -and $Name -like $_ }).Count }
$gone=@($list | Where-Object { Test-Hidden $_.Gpo }); $list=@($list | Where-Object { -not (Test-Hidden $_.Gpo) }); $hand=@($hand | Where-Object { -not (Test-Hidden $_.Gpo) }); $win=@($win | Where-Object { $_.AlsoIn -or -not (Test-Hidden $_.FromGpo) })
$list | Export-Csv "$Out\gpos.csv" -NoTypeInformation -Encoding UTF8; $win | Export-Csv "$Out\settings.csv" -NoTypeInformation -Encoding UTF8
if($overlap.Count){ $overlap | Export-Csv "$Out\overlaps.csv" -NoTypeInformation -Encoding UTF8 }; if($hand.Count){ $hand | Export-Csv "$Out\by-hand.csv" -NoTypeInformation -Encoding UTF8 }
"$($gpos.Count) GPOs backed up. $(@($list | Where-Object State -eq 'Dead').Count) dead, $(@($list | Where-Object State -eq 'Check').Count) to check"
"$(@($list | Where-Object OnThisComputer -eq 'Yes').Count) of the listed GPOs reach $Computer, with $($win.Count) settings"
"$($overlap.Count) overlaps: $(@($overlap | Where-Object Result -eq 'Different values').Count) with different values, $(@($overlap | Where-Object Result -eq 'Same value').Count) with the same value"
"$(@($hand | Where-Object OnThisComputer -eq 'Yes').Count) items on this computer have to be moved by hand"
if($gone.Count){ "Hidden from the lists: $($gone.Count) GPOs" }; "Lists are in $Out"
