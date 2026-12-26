[![MECM with Shawn: Clean Up Messy GPOs](.github/gpo-cleanup.png)](https://www.youtube.com/watch?v=sfvkw_GWWac)

Three PowerShell scripts to turn a pile of old company GPOs into a few clean ones, sorted by topic, without changing what your PCs get. They go with the MECM with Shawn video [Clean Up Messy GPOs Without Breaking Anything](https://www.youtube.com/watch?v=sfvkw_GWWac).

| File | What it does | What it changes |
| --- | --- | --- |
| `Get-GpoOverview.ps1` | Backs up every GPO and writes four lists for one PC | Nothing in your domain |
| `New-CleanGpo.ps1` | Builds the new GPOs from the list you filled in | Makes new, unlinked GPOs. Never touches an existing one |
| `Compare-GpoOverview.ps1` | Compares two overviews of the same PC, before and after | Nothing |

## Before you start

- Windows PowerShell 5.1 on a computer with the Group Policy Management console.
- An account that can read every GPO. For `New-CleanGpo.ps1` it must also be allowed to create GPOs.
- If you downloaded the ZIP, unblock the scripts first: `Get-ChildItem *.ps1 | Unblock-File`
- **Keep the output folder private.** It holds a backup of every GPO in your domain, and the lists can show script command lines. Don't put it on an open share or in a public repository.

Replace `PC01`, the paths and the GPO names with your own.

## 1. List what you have

```powershell
.\Get-GpoOverview.ps1 -Computer PC01 -Out C:\GpoCleanup\before
```

| List | What's in it |
| --- | --- |
| `gpos.csv` | Every GPO: in use, dead or worth a check, and why |
| `overlaps.csv` | Every setting that more than one GPO sets on this PC, which GPO wins, and why |
| `settings.csv` | What this PC gets today, one row per setting |
| `by-hand.csv` | What the script can't move: scripts, software, preferences and other parts. Registry preferences are listed here too, but those in `settings.csv` can be moved from there |

`-Hide 'Lab - *'` leaves GPOs out of the lists by name. They still count when the winner is worked out.

If a list doesn't exist, there was nothing to put in it.

Turn the links of the dead GPOs off. Don't delete the GPOs yet.

## 2. Decide

Open `settings.csv` and write the name of the new GPO in the `NewGpo` column, for example `Contoso - Edge`. Rows you leave empty are skipped.

- Keep the value the PC gets today, even if it looks wrong. Change it later, as a separate change.
- Keep a GPO separate if it goes to different PCs, belongs to another team, or needs its own off switch.
- To turn a registry preference into a normal policy, change its `Kind` from `Preference` to `Admin template`.
- Save it as a comma-separated CSV with the same columns.

## 3. Build the new GPOs

```powershell
.\New-CleanGpo.ps1 -Settings C:\GpoCleanup\before\settings.csv -Out C:\GpoCleanup\new
```

The new GPOs aren't linked, so no PC gets them yet. Registry policies and registry preferences go straight in. The rest is written to files that you import in the Group Policy editor, under Computer Configuration, Policies, Windows Settings, Security Settings:

| File | Where to import it |
| --- | --- |
| `<GPO name>.inf` | Right-click **Security Settings**, **Import Policy** |
| `<GPO name> audit.csv` | **Advanced Audit Policy Configuration**, right-click **Audit Policies**, **Import Settings** |

The script lists every setting it couldn't write. Add those yourself, and everything you still need from `by-hand.csv`.

## 4. Move one PC

1. Link the new GPOs. Let only a pilot group apply them, and deny that group on the old ones.
2. A GPO that is meant for certain PCs, such as kiosks, keeps its own group from the first day.
3. Put one PC in the pilot group, restart it, and check it.
4. **Check a brand-new PC too.** An old PC can keep values after their GPO is gone, and that hides a setting you forgot.
5. Compare the lists:

```powershell
.\Get-GpoOverview.ps1 -Computer PC01 -Out C:\GpoCleanup\after
.\Compare-GpoOverview.ps1 -Before C:\GpoCleanup\before -After C:\GpoCleanup\after
```

This compares what the GPOs set, not what is on the PC, so check the PC itself as well.

To go back, take the PC out of the group and restart it. When everything matches, move the rest a few PCs at a time, then turn the old links off.

## What the scripts don't do

- User settings, drive maps, software installs and scripts aren't moved.
- WMI filters are named, not tested. Item-level targeting and loopback are only pointed out.
- GPOs linked to a site are reported, but not counted when the winner is worked out.
- Local policy isn't read.
- Moved registry preferences always use the action Update.

## Tested

In a small lab: one domain controller and two Windows 11 24H2 PCs. Twelve GPOs became four, and none of the settings I checked changed, on a PC that moved and on a brand-new one. Not tested: several domains or domain controllers, GPOs linked to a site, item-level targeting, and a real user signed in.

Back up first, and test with one PC before you change anything in production.

MIT License. See [LICENSE](LICENSE).
