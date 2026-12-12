#cloud-config
package_update: true

packages:
  - ubuntu-desktop
  - xrdp

# Give the default 'ubuntu' user a password so RDP (PAM) can log in.
chpasswd:
  expire: false
  list:
    - ubuntu:__XDRP_PASSWORD__

# GNOME over xrdp needs an Xorg session rather than Wayland.
write_files:
  - path: /home/ubuntu/.xsessionrc
    owner: ubuntu:ubuntu
    permissions: '0644'
    content: |
      export GNOME_SHELL_SESSION_MODE=ubuntu
      export XDG_CURRENT_DESKTOP=ubuntu:GNOME
      export XDG_CONFIG_DIRS=/etc/xdg/xdg-ubuntu:/etc/xdg

runcmd:
  - systemctl enable xrdp
  - systemctl enable xrdp-sesman
  - systemctl restart xrdp
  - systemctl restart xrdp-sesman
