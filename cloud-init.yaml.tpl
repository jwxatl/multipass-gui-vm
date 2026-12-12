#cloud-config
package_update: true

# Give the default 'ubuntu' user a password so RDP (PAM) can log in.
chpasswd:
  expire: false
  list:
    - ubuntu:__XDRP_PASSWORD__

# Install a lightweight desktop (XFCE) + xrdp.
# --no-install-recommends is what keeps the VM's network alive: the full GNOME
# desktop (ubuntu-desktop) pulls NetworkManager + systemd-resolved, which take
# over the wired interface from systemd-networkd and drop the network mid-
# provision. XFCE + xrdp don't touch the network stack.
runcmd:
  - DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends xfce4 xrdp xorgxrdp xorg
  # Tell xrdp to start an XFCE session. Written here (not via write_files)
  # because the ubuntu user doesn't exist yet when write_files runs.
  - sh -c 'echo startxfce4 > /home/ubuntu/.xsession && chown ubuntu:ubuntu /home/ubuntu/.xsession && chmod 755 /home/ubuntu/.xsession'
  - systemctl enable xrdp
  - systemctl enable xrdp-sesman
  - systemctl restart xrdp
  - systemctl restart xrdp-sesman
