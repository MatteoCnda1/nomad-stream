#!/bin/sh
# Installe ou met à jour le service de demandes de musique dans le LXC 103, depuis le laptop :
#   ./services/music-request/install.sh
# Le jeton est créé à la première installation (jamais affiché) et copié dans la config de
# Nomad (LXC 105) avec MUSIC_REQUEST_URL ; Nomad est redémarré pour le lire.
set -eu
here=$(dirname "$0")
PVE=${PVE:-root@192.168.1.118}
ssh "$PVE" 'mkdir -p /tmp/music-request'
scp -q "$here/music_request.py" "$here/sources.py" "$here/music-request.service" "$here/music-request.env.example" "$PVE:/tmp/music-request/"
ssh "$PVE" sh -s <<'REMOTE'
set -eu
for f in music_request.py sources.py music-request.service music-request.env.example; do
  pct push 103 /tmp/music-request/$f /tmp/$f
done
rm -rf /tmp/music-request
pct exec 103 -- sh -c '
  set -eu
  install -m 755 /tmp/music_request.py /opt/media/jobs/music_request.py
  install -m 644 /tmp/sources.py /opt/media/jobs/sources.py
  install -m 644 /tmp/music-request.service /etc/systemd/system/music-request.service
  mkdir -p /var/tmp/music-request /var/log/media-jobs
  if [ ! -f /etc/music-request.env ]; then
    tok=$(python3 -c "import secrets; print(secrets.token_urlsafe(32))")
    sed "s|^MUSIC_REQUEST_TOKEN=.*|MUSIC_REQUEST_TOKEN=$tok|" /tmp/music-request.env.example > /etc/music-request.env
    chmod 600 /etc/music-request.env
  fi
  rm -f /tmp/music_request.py /tmp/sources.py /tmp/music-request.service /tmp/music-request.env.example
  systemctl daemon-reload
  systemctl enable --now music-request
  systemctl restart music-request
'
# Jeton et adresse dans la config de Nomad (LXC 105), puis redémarrage de Nomad
tok=$(pct exec 103 -- sed -n "s/^MUSIC_REQUEST_TOKEN=//p" /etc/music-request.env)
printf "%s" "$tok" | pct exec 105 -- sh -c '
  tok=$(cat)
  f=/etc/nomad-stream.env
  cp -p $f $f.bak-music-request
  grep -v -e "^MUSIC_REQUEST_URL=" -e "^MUSIC_REQUEST_TOKEN=" $f > $f.new
  printf "MUSIC_REQUEST_URL=http://192.168.1.188:5057\nMUSIC_REQUEST_TOKEN=%s\n" "$tok" >> $f.new
  chmod --reference=$f $f.new && chown --reference=$f $f.new && mv $f.new $f
  systemctl restart nomad-stream
'
sleep 2
pct exec 103 -- systemctl is-active music-request
pct exec 105 -- curl -s -m 5 http://192.168.1.188:5057/health
REMOTE
