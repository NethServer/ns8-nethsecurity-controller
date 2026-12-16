#!/bin/sh

set -e

ovpn_network=${OVPN_NETWORK:-172.21.0.0}
ovpn_netmask=${OVPN_NETMASK:-255.255.0.0}
cn=${OVPN_CN:-nethsec}
ovpn_port=${OVPN_UDP_PORT:-1194}
tun=${OVPN_TUN:-tunsec}
tun_mtu=${OVPN_TUN_MTU:-1500}
mssfix=${OVPN_MSSFIX:-1450}
max_clients=${OVPN_MAX_CLIENTS:-1024}
pki=/etc/openvpn/pki
legacy=/etc/openvpn/pki-legacy

# easy-rsa defaults to RSA 2048
export EASYRSA_KEY_SIZE=${EASYRSA_KEY_SIZE:-4096}

# complete a PKI rotation cut short, before reading the PKI
/usr/local/bin/rotate-pki --recover

if [ ! -f $pki/ca.crt ] && [ ! -d $legacy ]; then
    cd /etc/openvpn
    EASYRSA_BATCH=1 /usr/share/easy-rsa/easyrsa init-pki
    EASYRSA_BATCH=1 EASYRSA_REQ_CN=$cn /usr/share/easy-rsa/easyrsa build-ca nopass
    EASYRSA_BATCH=1 EASYRSA_CERT_EXPIRE=3650 EASYRSA_REQ_CN=$cn /usr/share/easy-rsa/easyrsa build-server-full server nopass
    EASYRSA_BATCH=1 EASYRSA_CRL_DAYS=3650 EASYRSA_REQ_CN=$cn /usr/share/easy-rsa/easyrsa gen-crl
    cd -
fi

# during a rotation the old CA stays trusted and cross-signs the new one
if [ -d $legacy/capath ]; then
    ca_line="capath $legacy/capath"
    crl_file=$legacy/crl-bundle.pem
    extra_certs="extra-certs $legacy/cross.crt"
else
    ca_line="ca $pki/ca.crt"
    crl_file=$pki/crl.pem
    extra_certs=""
fi

if [ ! -d /etc/openvpn/ccd ]; then
    mkdir -p /etc/openvpn/ccd
fi

if [ ! -d /etc/openvpn/run ]; then
    mkdir -p /etc/openvpn/run
fi

if [ ! -d /etc/openvpn/proxy ]; then
    mkdir -p /etc/openvpn/proxy
fi

if [ ! -d /etc/openvpn/status ]; then
    mkdir -p /etc/openvpn/status
else
    find  /etc/openvpn/status -name "*.vpn" -delete 2>/dev/null || true
fi

cat << EOF > /etc/openvpn/server.conf
dev $tun
dev-type tun
disable-dco
# The host configures the tun: a rootless container cannot set its address, MTU or routes
ifconfig-noexec
route-noexec
server $ovpn_network $ovpn_netmask
push "route $ovpn_network $ovpn_netmask"

topology subnet
client-config-dir /etc/openvpn/ccd

ifconfig-pool-persist host-to-net.pool 0

port $ovpn_port
max-clients $max_clients
explicit-exit-notify 1
script-security 3
float
multihome

tun-mtu $tun_mtu
mssfix $mssfix

tls-server
remote-cert-tls server
# TLS 1.3 only: key exchange is always ECDHE (hybrid with ML-KEM when both ends support it), no DH file
tls-version-min 1.3
dh none
$ca_line
cert $pki/issued/server.crt
key $pki/private/server.key
$extra_certs
crl-verify $crl_file

client-connect /usr/local/bin/handle-connection
client-disconnect /usr/local/bin/handle-disconnection

# configuration for old easy RSA certs
remote-cert-ku e0 80
remote-cert-eku "TLS Web Client Authentication"

management /etc/openvpn/run/mgmt.sock unix

errors-to-stderr
keepalive 20 120
persist-tun
verb 3
EOF

# renew expiring certificates before starting the server
/usr/local/bin/renew-certs || echo "[entrypoint] certificate renewal failed"

exec "$@"
