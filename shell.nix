{ pkgs ? import <nixpkgs> {} }:
pkgs.mkShell {
  buildInputs = with pkgs; [
    # Node y gestor de paquetes
    nodejs
    pnpm

    # Para compilar módulos nativos (serialport)
    python3
    gnumake
    gcc
    pkg-config

    # Electron de nixpkgs
    electron

    # Librerías (ya no hacen falta todas si usas pkgs.electron,
    # pero udev sí es necesaria para serialport)
    udev
    glib
    nss
    nspr
    atk
    cups
    gtk3
    libdrm
    mesa
    expat
    libxcb
    libx11
    libxcomposite
    libxdamage
    libxext
    libxfixes
    libxrandr
    libxkbcommon
    pango
    cairo
    alsa-lib
    dbus
  ];

  shellHook = ''
    # Usar el Electron de Nix en lugar del binario descargado por npm
    export ELECTRON_OVERRIDE_DIST_PATH="${pkgs.electron}/bin"
    export ELECTRON_SKIP_BINARY_DOWNLOAD=1

    # Para que los módulos nativos encuentren libudev, etc.
    export LD_LIBRARY_PATH="${pkgs.lib.makeLibraryPath [ pkgs.udev pkgs.libxkbcommon pkgs.mesa pkgs.libdrm ]}:$LD_LIBRARY_PATH"
  '';
}