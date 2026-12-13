#cloud-config
package_update: true

# Give the default 'ubuntu' user a password so RDP (PAM) can log in.
chpasswd:
  expire: false
  list:
    - ubuntu:__XDRP_PASSWORD__

# Firefox menu launcher (the binary itself is installed in runcmd below).
write_files:
  - path: /usr/share/applications/firefox.desktop
    content: |
      [Desktop Entry]
      Name=Firefox
      Comment=Browse the web
      Exec=/opt/firefox/firefox %u
      Icon=/opt/firefox/browser/chrome/icons/default/default128.png
      Terminal=false
      Type=Application
      Categories=Network;WebBrowser;
      StartupNotify=true

# Install a lightweight desktop (XFCE) + xrdp.
# --no-install-recommends is what keeps the VM's network alive: the full GNOME
# desktop (ubuntu-desktop) pulls NetworkManager + systemd-resolved, which take
# over the wired interface from systemd-networkd and drop the network mid-
# provision. XFCE + xrdp don't touch the network stack.
runcmd:
  - DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends xfce4 xrdp xorgxrdp xorg
  # xrdp must be able to read its TLS private key (/etc/ssl/private/ssl-cert-
  # snakeoil.key, mode 640 root:ssl-cert). The xrdp package doesn't always put
  # the xrdp user in ssl-cert, which breaks every RDP connection with
  # "Cannot read private key file /etc/xrdp/key.pem: Permission denied".
  - adduser xrdp ssl-cert
  # Tell xrdp to start an XFCE session. Written here (not via write_files)
  # because the ubuntu user doesn't exist yet when write_files runs.
  - sh -c 'echo startxfce4 > /home/ubuntu/.xsession && chown ubuntu:ubuntu /home/ubuntu/.xsession && chmod 755 /home/ubuntu/.xsession'
  - systemctl enable xrdp
  - systemctl enable xrdp-sesman
  - systemctl restart xrdp
  - systemctl restart xrdp-sesman
  # Firefox: Mozilla's official arm64 tarball (Ubuntu's snap firefox is flaky
  # in VMs, and Google Chrome has no arm64 Linux build). libasound2t64 is the
  # audio lib Firefox links against; --no-install-recommends didn't pull it in.
  - DEBIAN_FRONTEND=noninteractive apt-get install -y libasound2t64
  - sh -c 'curl -fsSL -o /tmp/firefox.tar.xz "https://download.mozilla.org/?product=firefox-latest-ssl&os=linux64-aarch64&lang=en-US" && tar -xJf /tmp/firefox.tar.xz -C /opt && ln -sf /opt/firefox/firefox /usr/local/bin/firefox && rm -f /tmp/firefox.tar.xz'
  - update-alternatives --install /usr/bin/x-www-browser x-www-browser /usr/local/bin/firefox 70
  - update-alternatives --set x-www-browser /usr/local/bin/firefox
