# Forza Horizon 6 Wine patches, from Highball (GPL-3.0)

Copied verbatim from https://github.com/gauthierpiarrette/highball-engine/tree/main/patches
(Gauthier Piarrette, GPL-3.0). These are the three the recipe names as "the ones for Forza":

- `0017` GetIntegratedDisplaySize stub (kernelbase): FH6 calls it once its window is up; without the
  export the loader's unimplemented-function thunk aborts the game.
- `0018` commit charge = phys_footprint (ntdll): FH6 read address space (tens of GB under Rosetta) as
  memory used and warned "87 GB / 32 GB".
- `0019` CredEnumerate empty Keychain is not an error (advapi32): the Xbox Live sign-in was asked for
  on every launch because the saved device key was never found.

They apply on CrossOver 26.3 Wine sources, the same base this engine is built from.
