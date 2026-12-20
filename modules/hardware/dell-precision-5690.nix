{
  inputs,
  ...
}:
{
  flake-file.inputs.nixos-hardware.url = "github:nixos/nixos-hardware";

  flake.modules.nixos.dell-precision-5690 =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      gpuOffloadEnv = ''
        unset __EGL_VENDOR_LIBRARY_FILENAMES
        unset VK_DRIVER_FILES
        export __NV_PRIME_RENDER_OFFLOAD=1
        export __NV_PRIME_RENDER_OFFLOAD_PROVIDER=NVIDIA-G0
        export __GLX_VENDOR_LIBRARY_NAME=nvidia
        export __VK_LAYER_NV_optimus=NVIDIA_only
        export __GL_SHADER_DISK_CACHE_SIZE=8589934592
      '';
    in
    {
      key = "den:nixos.dell-precision-5690";
      imports = [
        inputs.nixos-hardware.nixosModules.common-pc-ssd
        inputs.nixos-hardware.nixosModules.common-pc-laptop
        inputs.nixos-hardware.nixosModules.common-gpu-nvidia
        "${inputs.nixos-hardware}/common/cpu/intel/meteor-lake"
        "${inputs.nixos-hardware}/common/gpu/nvidia/ada-lovelace"
        {
          # fprintAuth defaults to services.fprintd.enable for *every* PAM
          # service; this flips that to off so each one has to opt in below.
          key = "den:nixos.dell-precision-5690#fprint-opt-in";
          options.security.pam.services = lib.mkOption {
            type = lib.types.attrsOf (lib.types.submodule { config.fprintAuth = lib.mkDefault false; });
          };
        }
      ];

      # All displays hang off the Intel iGPU; the dGPU is PRIME-offload only.
      # Unpinned, wlroots picks NVIDIA and copies across GPUs every frame, which
      # froze Firefox screen-share on a single frame. WLR_DRM_DEVICES is
      # colon-separated so /dev/dri/by-path names split into garbage, and cardN
      # is not stable across boots -- hence a colon-free symlink by PCI slot.
      services.udev.extraRules = ''
        SUBSYSTEM=="drm", ENV{DEVTYPE}=="drm_minor", KERNEL=="card[0-9]*", KERNELS=="0000:00:02.0", SYMLINK+="dri/intel"
      '';
      environment.sessionVariables = {
        WLR_DRM_DEVICES = "/dev/dri/intel";
        # libglvnd sorts 10_nvidia.json ahead of 50_mesa.json and Vulkan probes
        # nvidia_icd.json, causing Sway and browsers to hold /dev/nvidia0 open
        # permanently and block D3cold. gpu-offload unsets both.
        __EGL_VENDOR_LIBRARY_FILENAMES = "/run/opengl-driver/share/glvnd/egl_vendor.d/50_mesa.json:/run/opengl-driver-32/share/glvnd/egl_vendor.d/50_mesa.json";
        VK_DRIVER_FILES = "/run/opengl-driver/share/vulkan/icd.d/intel_icd.x86_64.json:/run/opengl-driver-32/share/vulkan/icd.d/intel_icd.i686.json";
      };

      # Enables dGPU power-down during s2idle (the only sleep mode on this board).
      boot.extraModprobeConfig = ''
        options nvidia NVreg_EnableS0ixPowerManagement=1
      '';

      environment.systemPackages = [
        (pkgs.writeShellScriptBin "gpu-offload" ''
          ${gpuOffloadEnv}
          exec "$@"
        '')
      ];

      # Run Steam itself under PRIME offload so fossilize_replay pre-compiles
      # Vulkan shaders for the dGPU instead of the session-pinned Intel iGPU.
      # Wake the dGPU before bwrap starts so Steam's -child-update-ui does not
      # block on D3cold resume while holding ~/.steam/steam.pipe open across
      # the SteamRT3 re-exec.
      # Recommended Steam Launch Options on this host (disables cross-GPU direct scan-out):
      #   gamescope --force-composition -w 2560 -h 1440 -W 2560 -H 1440 -r 60 -o 30 -f -- %command%
      programs.steam.package = lib.mkIf config.programs.steam.enable (
        pkgs.steam.override {
          extraPreBwrapCmds = ''
            ${lib.getExe' config.hardware.nvidia.package.bin "nvidia-smi"} -L >/dev/null 2>&1 || true
          '';
          extraProfile = gpuOffloadEnv;
        }
      );

      hardware = {
        enableRedistributableFirmware = lib.mkDefault true;
        enableAllFirmware = lib.mkDefault true;

        graphics.enable = lib.mkDefault true;

        cpu.intel.npu.enable = lib.mkDefault true;

        # CDI generation for the NVIDIA discrete GPU. Lives here (not in the
        # podman feature) because the toolkit asserts that nvidia drivers are
        # actually present -- enabling it unconditionally on every podman host
        # breaks any non-NVIDIA host (e.g. appa, which only has an Intel iGPU).
        # The QEMU vmVariant has no GPU to passthrough, so the same assertion
        # would trip there; disable it via the vmVariant override below.
        nvidia-container-toolkit.enable = lib.mkDefault true;

        nvidia = {
          modesetting.enable = lib.mkDefault true;
          nvidiaSettings = lib.mkDefault true;
          dynamicBoost.enable = lib.mkDefault true;

          powerManagement = {
            enable = lib.mkDefault true;
            finegrained = lib.mkDefault true;
          };

          prime = {
            intelBusId = lib.mkDefault "PCI:0:2:0";
            nvidiaBusId = lib.mkDefault "PCI:1:0:0";
            offload.enableOffloadCmd = lib.mkForce false;
          };
        };
      };

      services = {
        fprintd.enable = lib.mkDefault true;
        fwupd.enable = lib.mkDefault true;
        hardware.bolt.enable = lib.mkDefault true;
        pcscd.enable = lib.mkDefault true;
        thermald.enable = lib.mkDefault true;
      };

      security.pam.services = {
        sudo.fprintAuth = true;
        sudo-i.fprintAuth = true;
      };

      # No real GPU inside QEMU, so the nvidia-container-toolkit assertion
      # ("requires nvidia drivers") fires when the host's vmVariant is
      # evaluated as part of `nix flake check`. Force-off in the vmVariant.
      virtualisation.vmVariant.hardware = {
        nvidia-container-toolkit.enable = lib.mkForce false;
        nvidia.dynamicBoost.enable = lib.mkForce false;
      };

      # Off the boot critical path (~5.4s): podman-immich-ml pulls it in on
      # demand via wants/after instead of blocking multi-user.target every boot.
      systemd.services.nvidia-container-toolkit-cdi-generator =
        lib.mkIf config.hardware.nvidia-container-toolkit.enable
          {
            wantedBy = lib.mkForce [ ];
          };
    };
}
