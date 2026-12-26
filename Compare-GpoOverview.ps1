<# Compares two overview folders of the same computer, before and after a cleanup. It reads the lists only.
   It shows what the GPOs set, not what is on the computer. That matters: some old values stay on a computer
   after their GPO is gone, and hide a setting you forgot. Compare the computer itself as well. #>
[CmdletBinding()]param([Parameter(Mandatory)][string]$Before,[Parameter(Mandatory)][string]$After)
$ErrorActionPreference='Stop'
function Read-List([string]$Folder){ $h=@{}
  foreach($r in Import-Csv -LiteralPath (Join-Path $Folder 'settings.csv')){ $h[$(if($r.Kind -eq 'Audit policy'){"Audit: $($r.Setting)"}else{$r.Setting})]=$r.Value }
  $f=Join-Path $Folder 'by-hand.csv'; if(Test-Path -LiteralPath $f){ foreach($r in Import-Csv -LiteralPath $f | Where-Object { $_.OnThisComputer -eq 'Yes' -and $_.Part -ne 'Preference: Registry' }){ $h["$($r.Side), $($r.Part): $($r.Detail)"]='present' } }; return $h }
$a=Read-List $Before; $b=Read-List $After; $n=0
$out=foreach($k in @($a.Keys)+@($b.Keys) | Sort-Object -Unique){ if($a.ContainsKey($k) -and $b.ContainsKey($k) -and $a[$k] -ceq $b[$k]){ continue }; $n++; $k; "    $(if($a.ContainsKey($k)){$a[$k]}else{'(not set)'})  ->  $(if($b.ContainsKey($k)){$b[$k]}else{'(not set)'})" }
"$($a.Count) items before, $($b.Count) after. $n different"; $out
