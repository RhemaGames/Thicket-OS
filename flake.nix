{
  description = "Thicket-OS: NixOS for Thicket arcade machines";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

  outputs = { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs { inherit system; overlays = [ self.overlays.default ]; };
      arcade = nixpkgs.lib.nixosSystem {
        inherit system;
        modules = [ self.nixosModules.default ./hosts/arcade.nix ];
      };
    in {
      overlays.default = final: prev: {
        thicket-service = final.callPackage ./pkgs/thicket-service.nix { };
        thicket-arcade = final.callPackage ./pkgs/thicket-arcade.nix { };
      };

      nixosModules = {
        thicket-service = ./modules/thicket-service.nix;
        arcade = ./modules/arcade.nix;
        updates = ./modules/updates.nix;
        machine = ./modules/machine.nix;
        default = {
          imports = [ ./modules/thicket-service.nix ./modules/arcade.nix ./modules/updates.nix ./modules/machine.nix ];
          nixpkgs.overlays = [ self.overlays.default ];
        };
      };

      # every arcade runs this system; its own settings are in /etc/thicket-os (hosts/arcade.nix)
      nixosConfigurations.arcade = arcade;

      nixosConfigurations.installer = nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs.arcadeSystem = arcade;
        modules = [ { nixpkgs.overlays = [ self.overlays.default ]; } ./installer/iso.nix ];
      };

      packages.${system} = {
        inherit (pkgs) thicket-service thicket-arcade;
        iso = self.nixosConfigurations.installer.config.system.build.isoImage;
        default = pkgs.thicket-arcade;
      };

      checks.${system} = {
        arcade = import ./tests/arcade.nix { inherit pkgs self; };
        server = import ./tests/server.nix { inherit pkgs self; };
        installer = import ./tests/installer.nix { inherit pkgs self; };
      };
    };
}
