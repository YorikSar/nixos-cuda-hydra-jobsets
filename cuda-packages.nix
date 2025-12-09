{
  # The platforms supported by the NixOS-CUDA Hydra instance
  supportedSystems ? [
    "x86_64-linux"
    # "aarch64-linux"
  ],
  # The system evaluating this expression
  # TODO: automatically detect?
  currentSystem ? builtins.currentSystem or "x86_64-linux",

  # The nixpkgs instance
  nixpkgs,
  ...
}@args:

let
  lib = import "${nixpkgs}/lib";
  mkReleaseLib = import "${nixpkgs}/pkgs/top-level/release-lib.nix";

  nixpkgsConfig = {
    # TODO: why not simply "allowUnfree = true"?
    # allowUnfreePredicate =
    #   let
    #     cudaLib = (import "${nixpkgs}/pkgs/development/cuda-modules/_cuda").lib;
    #   in
    #   cudaLib.allowUnfreeCudaPredicate;
    allowUnfree = true;
    cudaSupport = true;
    inHydra = true;

    # Don't evaluate duplicate and/or deprecated attributes
    allowAliases = false;
  };

  # Attributes passed to nixpkgs.
  nixpkgsArgs = {
    config = nixpkgsConfig;
    __allowFileset = false;
  };

  release-lib = mkReleaseLib (
    {
      inherit supportedSystems nixpkgsArgs;
      system = currentSystem;
    }
    // lib.intersectAttrs (lib.functionArgs mkReleaseLib) args
  );

  release-libNoCUDA = mkReleaseLib (
    {
      inherit supportedSystems;
      nixpkgsArgs = nixpkgsArgs // {
        config = nixpkgsArgs.config // {
          cudaSupport = false;
        };
      };
      system = currentSystem;
    }
    // lib.intersectAttrs (lib.functionArgs mkReleaseLib) args
  );

  # Keep hot path free of unnecessary lookups
  inherit (lib)
    getAttrFromPath
    isDerivation
    mapAttrs
    ;

  inherit (release-lib)
    getPlatforms
    hydraJob'
    forMatchingSystems
    pkgsFor
    ;

  pkgsNoCudaFor = release-libNoCUDA.pkgsFor;

  # Like release-lib.recursiveMapPackages, but remember the path
  recursiveMapPackages' =
    path: f:
    mapAttrs (
      name: value:
      if isDerivation value then
        f (path ++ [ name ]) value
      else if value.recurseForDerivations or false || value.recurseForRelease or false then
        recursiveMapPackages' (path ++ [ name ]) f value
      else
        [ ]
    );

  jobs = recursiveMapPackages' [ ] (
    path: pkg:
    forMatchingSystems (getPlatforms pkg) (
      system:
      let
        pkgCuda = getAttrFromPath path (pkgsFor system);
        pkgNoCuda = getAttrFromPath path (pkgsNoCudaFor system);
        pkg = if pkgNoCuda.drvPath == pkgCuda.drvPath then null else pkgCuda;
      in
      hydraJob' pkg
    )
  ) (pkgsFor currentSystem);
in
jobs
