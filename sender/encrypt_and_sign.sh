#!/bin/bash
set -e #enforces strict error handling (kills the script if any command fails)
umask 077 # enforces strict local read/write permissions (0600) for all generated files

echo "==================================================="
echo "   SECURE PAYLOAD DEPLOYMENT PIPELINE - SENDER"
echo "==================================================="

#file pointers
PAYLOAD="load.txt"
SIGNING_KEY="rsa_signing_private_key.pem"
TRANSPORT_KEY="rsa_transport_public_key.pem"

#checking if the file exists
echo "[*] Checking file existence"
for file in "$PAYLOAD" "$SIGNING_KEY" "$TRANSPORT_KEY"; do
	if [ ! -f "$file" ]; then
		echo "ERROR: $file is missing"
		echo "ABORTING"
		exit 1
	fi
done
echo "	files exist"
echo

#AES Key generation
echo "[*] Generating Ephemeral AES key and IV"
openssl rand -hex 32 > aes_key.txt
openssl rand -hex 16 > aes_iv.txt
echo

#Encryptions
echo "[*] Encrypting Payload (AES-256-CBC)"
openssl enc -aes-256-cbc -K "$(cat aes_key.txt)" -iv "$(cat aes_iv.txt)" -in "$PAYLOAD" -out aes_encrypted_load.bin
echo "[*] Wrapping the AES Key (RSA-4096)"
openssl pkeyutl -encrypt -pubin -inkey "$TRANSPORT_KEY" -in aes_key.txt -out rsa_encrypted_aes_key.bin
echo

#Manifest and Signing
echo "[*] Generating Anti-Replay Timestamp"
date +%s > timestamp.txt
echo "[*] Building the Manifest"
cat aes_encrypted_load.bin rsa_encrypted_aes_key.bin aes_iv.txt timestamp.txt > deployment_manifest.bin
echo "[*] Signing the Manifest with Identity Private Key"
openssl dgst -sha256 -sign "$SIGNING_KEY" -out deployment_signature.sig deployment_manifest.bin
echo

#Memory Sanitization
echo "[*] Sanitizing Environment (Destroying plaintext keys)"
shred -u aes_key.txt
shred -u deployment_manifest.bin
echo

echo "==================================================="
echo "        SUCCESS: DEPLOYMENT PACKAGE READY"
echo "==================================================="

# --- 7. OTA NETWORK SERVER ---
echo "[*] Spinning up untrusted HTTP server on Port 8000."
echo "    The server will self-terminate in 65 seconds to match the Anti-Replay window."
echo

set +e 
timeout 65 python3 -m http.server 8000
set -e

# Automated execution cleanup (Runs when timeout hits or server closes)
echo "[*] Deployment window closed. Purging transport artifacts..."
rm -f aes_encrypted_load.bin rsa_encrypted_aes_key.bin aes_iv.txt timestamp.txt deployment_signature.sig

echo "	Sender pipeline completely secured and terminated."
