<# Builds the new GPOs from settings.csv, after you filled in the NewGpo column. Rows without a NewGpo stay where they are.
   It only makes new GPOs. They aren't linked, so no computer gets them. It never changes an existing GPO.
   Registry policies and registry preferences go straight in. To turn a preference into a policy, change its Kind to 'Admin template'.
   Security options, user rights, account policies and audit policies have no cmdlet: they are written to files in -Out,
   and you import those in the Group Policy editor. Everything in by-hand.csv is still yours to move. Windows PowerShell 5.1. #>
[CmdletBinding()]param([Parameter(Mandatory)][string]$Settings,[Parameter(Mandatory)][string]$Out)
$ErrorActionPreference='Stop'; Import-Module GroupPolicy
$rows=@(Import-Csv -LiteralPath $Settings | Where-Object { "$($_.NewGpo)".Trim() }); if(-not $rows.Count){ throw 'No row has a NewGpo' }
$names=@($rows.NewGpo | ForEach-Object { $_.Trim() } | Sort-Object -Unique); $have=@((Get-GPO -All).DisplayName); $clash=@($names | Where-Object { $_ -in $have }); if($clash.Count){ throw "These GPOs already exist: $($clash -join ', ')" }
if((Test-Path -LiteralPath $Out) -and @(Get-ChildItem -LiteralPath $Out).Count){ throw "$Out is not empty. Use a new folder" }
New-Item $Out -ItemType Directory -Force | Out-Null; $Out=(Resolve-Path -LiteralPath $Out).ProviderPath
$types=@{'1'='String';'2'='ExpandString';'4'='DWord';'7'='MultiString';'11'='QWord';'REG_SZ'='String';'REG_EXPAND_SZ'='ExpandString';'REG_DWORD'='DWord';'REG_QWORD'='QWord'}
$hand=@(); $plan=@(foreach($r in $rows){
  $w=''; if($r.Kind -in 'Admin template','Preference'){ $w='registry'
    if($r.Setting -notmatch '^(HK(?:LM|CU)\\.*?[^\\])\\(\\\\.*|[^\\]*)$'){ $w='' }else{ $key=$Matches[1]; $name=$Matches[2] }
    if(-not $types.ContainsKey($r.Type) -or -not $name -or $name -like '`*`**' -or $r.Value -like '(delete*' -or $r.Value -like '* (only for some*' -or ($r.Kind -eq 'Preference' -and $types[$r.Type] -in 'MultiString','QWord')){ $w='' } }
  elseif($r.Kind -in 'Security option','User right','Account policy'){ $w='security' }elseif($r.Kind -eq 'Audit policy'){ $w='audit' }
  if(-not $w){ $hand+=$r; continue }
  $v=$r.Value; if($w -eq 'registry'){ $t=$types[$r.Type]; $v=switch($t){ 'DWord' { [BitConverter]::ToInt32([BitConverter]::GetBytes([uint32]$r.Value),0) } 'QWord' { [BitConverter]::ToInt64([BitConverter]::GetBytes([uint64]$r.Value),0) } 'MultiString' { ,[string[]]($r.Value -split '\|') } default { $r.Value } } }
  [pscustomobject]@{Row=$r;Way=$w;Key=$key;Name=$name;Type=$t;Value=$v} })
foreach($n in $names){
  $mine=@($plan | Where-Object { $_.Row.NewGpo.Trim() -eq $n }); $g=New-GPO -Name $n -Comment "Built from $(Split-Path $Settings -Leaf) on $(Get-Date -Format yyyy-MM-dd)"
  foreach($p in $mine | Where-Object Way -eq 'registry'){
    if($p.Row.Kind -eq 'Preference'){ Set-GPPrefRegistryValue -Guid $g.Id -Context Computer -Action Update -Key $p.Key -ValueName $p.Name -Type $p.Type -Value $p.Value | Out-Null }
    else{ Set-GPRegistryValue -Guid $g.Id -Key $p.Key -ValueName $p.Name -Type $p.Type -Value $p.Value | Out-Null } }
  $file=$n -replace '[\\/:*?"<>|]','_'; $s=@($mine | Where-Object Way -eq 'security'); $a=@($mine | Where-Object Way -eq 'audit')
  if($s.Count){ $inf=@('[Unicode]','Unicode=yes','[Version]','signature="$CHICAGO$"','Revision=1')
    $x=@($s | Where-Object { $_.Row.Kind -eq 'Account policy' }); if($x.Count){ $inf+='[System Access]'; $inf+=$x | ForEach-Object { "$($_.Row.Setting) = $(if($_.Value -match '^-?\d+$'){$_.Value}else{'"'+$_.Value+'"'})" } }
    $x=@($s | Where-Object { $_.Row.Kind -eq 'Security option' }); if($x.Count){ $inf+='[Registry Values]'; $inf+=$x | ForEach-Object { "$($_.Row.Setting -replace '^HKLM','MACHINE')=$($_.Row.Type),$(if($_.Row.Type -in '1','2'){'"'+$_.Value+'"'}else{$_.Value})" } }
    $x=@($s | Where-Object { $_.Row.Kind -eq 'User right' }); if($x.Count){ $inf+='[Privilege Rights]'; $inf+=$x | ForEach-Object { "$($_.Row.Setting) = $($_.Value)" } }
    [IO.File]::WriteAllText("$Out\$file.inf",(($inf -join "`r`n")+"`r`n"),[Text.Encoding]::Unicode) }
  if($a.Count){ $t=@{'0'='No Auditing';'1'='Success';'2'='Failure';'3'='Success and Failure';'4'='No Auditing'}
    [IO.File]::WriteAllText("$Out\$file audit.csv",((@('Machine Name,Policy Target,Subcategory,Subcategory GUID,Inclusion Setting,Exclusion Setting,Setting Value')+@($a | ForEach-Object { ",System,$($_.Row.Setting),$($_.Row.Type),$($t["$($_.Value)"]),,$($_.Value)" })) -join "`r`n")+"`r`n",[Text.Encoding]::ASCII) }
  $n; "    $(@($mine | Where-Object Way -eq 'registry').Count) settings written"
  if($s.Count){ "    import $file.inf: $($s.Count) security settings" }; if($a.Count){ "    import $file audit.csv: $($a.Count) audit settings" } }
if($hand.Count){ ''; "$($hand.Count) settings to add by hand:"; $hand | ForEach-Object { "    $($_.NewGpo): $($_.Setting) = $($_.Value)" } }
''; 'Nothing is linked yet. Files to import are in '+$Out
