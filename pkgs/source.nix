# The release tarball of NAME: local/NAME-<version>-linux-x86_64.tar.gz when there is one (ci.sh and the tests,
# with `path:` flake refs, which include untracked files), else the published one from sources.json.
{ lib, fetchurl }:
name:
let
  localDir = ../local;
  re = "${name}-([0-9][0-9.]*)-linux-x86_64\\.tar\\.gz";
  locals =
    if builtins.pathExists localDir
    then lib.filter (f: builtins.match re f != null) (builtins.attrNames (builtins.readDir localDir))
    else [ ];
  published = (lib.importJSON ../sources.json).${name};
in
if locals != [ ] then
  let f = lib.last (lib.sort lib.versionOlder locals); in {
    version = lib.head (builtins.match re f);
    src = localDir + "/${f}";
  }
else if published.sha256 == "" then
  throw "${name} ${published.version} isn't published yet: put its tarball in local/ (see README)"
else {
  inherit (published) version;
  src = fetchurl { inherit (published) url sha256; };
}
