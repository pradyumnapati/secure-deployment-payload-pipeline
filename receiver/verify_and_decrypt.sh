#!/bin/bash
set -e #enforces strict error handling (kills the script if any command fails)
umask 077 # enforces strict local read/write permissions (0600) for all generated files

echo "==================================================="
echo "   SECURE PAYLOAD DEPLOYMENT PIPELINE - RECEIVER"
echo "==================================================="

#file pointers
ENCRYPTED_PAYLOAD="aes_encrypted_load.bin"
ENCRYPTED_KEY="rsa_encrypted_aes_key.bin"
IV="aes_iv.txt"
SIGNATURE="deployment_signature.sig"
TIMESTAMP_FILE="timestamp.txt"
PUBLIC_SIGNING_KEY="rsa_signing_public_key.pem"
TRANSPORT_PRIVATE_KEY="rsa_transport_private_key.pem"

#OTA Network Pull
read -p "Enter the Build Server IP Address: " VM_IP

if [ -z "$VM_IP" ]; then #if no value was entered
	echo "ERROR: No IP address provided."
	echo "ABORTING"
	exit 1
fi

echo "[*] Validating route to deployment server on $VM_IP:8000..."
set +e #catches failure instead of exiting without warning
curl -I -s --connect-timeout 3 "http://$VM_IP:8000/" > /dev/null
HTTP_STATUS=$?
set -e

if [ $HTTP_STATUS -ne 0 ]; then
	echo "CRITICAL NETWORK ERROR: Cannot establish connection to $VM_IP on Port 8000."
	echo "	Is the Python HTTP server running?"
	echo "	Did you enter the correct Bridged IP address?"
	echo "ABORTING"
	exit 1
fi
echo "	Connection verified. Server is responding."
echo

echo "Initiating Network Transfer"
echo "[*] Pulling assets across an untrusted network (HTTP) from $VM_IP"
curl -s -f -O "http://$VM_IP:8000/$ENCRYPTED_PAYLOAD"
curl -s -f -O "http://$VM_IP:8000/$ENCRYPTED_KEY"
curl -s -f -O "http://$VM_IP:8000/$IV"
curl -s -f -O "http://$VM_IP:8000/$SIGNATURE"
curl -s -f -O "http://$VM_IP:8000/$TIMESTAMP_FILE"
echo "	Network Transfer Complete"
echo

#Checking if the file exists
echo "[*] Checking file existence and Out-of-Band Keys"
for file in "$ENCRYPTED_PAYLOAD" "$ENCRYPTED_KEY" "$IV" "$SIGNATURE" "$TIMESTAMP_FILE" "$PUBLIC_SIGNING_KEY" "$TRANSPORT_PRIVATE_KEY"; do
	if [ ! -f "$file" ]; then
		echo "ERROR: $file is missing. (Did you transfer the public key out-of-band?)"
		echo "ABORTING"
		exit 1
	fi
done
echo "	files exist"
echo

#Reconstructing Manifest
echo "[*] Reconstructing Deployment Manifest"
cat "$ENCRYPTED_PAYLOAD" "$ENCRYPTED_KEY" "$IV" "$TIMESTAMP_FILE" > deployment_manifest.bin
echo

#Authentications
echo "[*] Authenticating Manifest against the Identity Public Key"
set +e
VERIFY_RESULT=$(openssl dgst -sha256 -verify "$PUBLIC_SIGNING_KEY" -signature "$SIGNATURE" deployment_manifest.bin 2>&1)
set -e

if [[ "$VERIFY_RESULT" != *"Verified OK"* ]]; then
	echo "ALERT: SIGNATURE VERIFICATION FAILED. TAMPERING DETECTED."
	echo "[*] Purging corrupted network files"
	shred -u deployment_manifest.bin "$ENCRYPTED_PAYLOAD" "$ENCRYPTED_KEY" "$IV" "$SIGNATURE" "$TIMESTAMP_FILE"
	exit 1
fi
echo "	Signature Verified"

#Anti-Replay Gate
echo "[*] Validating Anti-Replay Timestamp"
MANIFEST_TIME=$(cat "$TIMESTAMP_FILE")

#Strict Regex Validation. Is it exclusively digits?
if ! [[ "$MANIFEST_TIME" =~ ^[0-9]+$ ]]; then
	echo "ALERT: INVALID TIMESTAMP FORMAT."
	echo "[*] Purging compromised assets"
	shred -u deployment_manifest.bin "$ENCRYPTED_PAYLOAD" "$ENCRYPTED_KEY" "$IV" "$SIGNATURE" "$TIMESTAMP_FILE"
	exit 1
fi

CURRENT_TIME=$(date +%s)
TIME_DIFF=$(( CURRENT_TIME - MANIFEST_TIME ))

# Convert to absolute value
if [ $TIME_DIFF -lt 0 ]; then
	TIME_DIFF=$(( TIME_DIFF * -1 ))
fi

if [ $TIME_DIFF -gt 60 ]; then
	echo "ALERT: REPLAY ATTACK DETECTED. Timestamp expired by $TIME_DIFF seconds."
	echo "[*] Purging compromised assets"
	shred -u deployment_manifest.bin "$ENCRYPTED_PAYLOAD" "$ENCRYPTED_KEY" "$IV" "$SIGNATURE" "$TIMESTAMP_FILE"
	exit 1
fi
echo "	Timestamp Valid (Freshness: $TIME_DIFF seconds)"
echo

#Decryption
echo "[*] Unwrapping AES Key (RSA-4096)"
openssl pkeyutl -decrypt -inkey "$TRANSPORT_PRIVATE_KEY" -in "$ENCRYPTED_KEY" -out decrypted_aes_key.txt
echo "[*] Decrypting Payload (AES-256)"
openssl enc -aes-256-cbc -d -K "$(cat decrypted_aes_key.txt)" -iv "$(cat $IV)" -in "$ENCRYPTED_PAYLOAD" -out decrypted_payload.txt
echo

#Memory Sanitization
echo "[*] Sanitizing Environment (Zeroing plaintext keys)"
shred -u decrypted_aes_key.txt
shred -u deployment_manifest.bin
shred -u "$TIMESTAMP_FILE"
echo

echo "==================================================="
echo "   SUCCESS: PAYLOAD AUTHENTICATED AND DECRYPTED"
echo "==================================================="
echo

# Operational Cleanup
echo "[*] Cleaning up encrypted network artifacts"
rm -f "$ENCRYPTED_PAYLOAD" "$ENCRYPTED_KEY" "$IV" "$SIGNATURE"