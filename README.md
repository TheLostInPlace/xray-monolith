# xray-monolith (fork)

This is a personal fork of [themrdemonized/xray-monolith](https://github.com/themrdemonized/xray-monolith), the X-Ray engine build used by Anomaly. It holds the branches for my pull requests to upstream and a test build workflow.

For the engine itself, releases and the changelog, go to the upstream repository.

## Branches

| Branch | Purpose |
|---|---|
| `ci` | Default branch. It holds this README and the test build workflow, with no engine source. |
| `main`, `dev` | Mirrors of upstream `main` and `dev`. |
| Other branches | Heads of open pull requests to upstream. |

Pull requests to upstream target `dev`.

## Test builds

The **Test build** workflow builds any branch, tag or commit of this repository. Start it from the Actions tab with **Run workflow** and enter the ref. You can choose DX11, DX11-AVX or both, and on a branch with the DX12 renderer also DX12-AVX, alone or together with DX11-AVX.

A DX11 build uploads one artifact in the release layout, kept for 14 days:

```
bin/        AnomalyDX11.exe, AnomalyDX11AVX.exe and their pdbs
db/mods/    00_modded_exes_gamedata.db0
```

To test it, copy `bin` and `db` over an Anomaly install.

A DX12 build uploads the DX12 download zip with its SHA256, and the pdb, kept for 30 days. Tick **Make a draft prerelease from the DX12 download** to get a draft prerelease with that zip. It stays a draft until I publish it.
