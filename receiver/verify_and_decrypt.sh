#!/bin/bash
set -e

echo "==================================================="
echo "  SECURE PAYLOAD DEPLOYMENT PIPELINE - RECEIVER"
echo "==================================================="

#file pointers
ENCRYPTED_PAYLOAD="aes_encrypted_load.bin"
ENCRYPTED_KEY="rsa_encrypted_aes_key.bin"
IV="aes_iv.txt"
SIGNATURE="deployment_signature.sig"
PUBLIC_SIGNING_KEY="rsa_signing_public_key.pem"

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
curl -s -O "http://$VM_IP:8000/$ENCRYPTED_PAYLOAD"
curl -s -O "http://$VM_IP:8000/$ENCRYPTED_KEY"
curl -s -O "http://$VM_IP:8000/$IV"
curl -s -O "http://$VM_IP:8000/$SIGNATURE"
curl -s -O "http://$VM_IP:8000/$PUBLIC_SIGNING_KEY"
echo "	Network Transfer Complete"
echo

#Checking if the file exists
echo "[*] Checking file existence"
for file in "$ENCRYPTED_PAYLOAD" "$ENCRYPTED_KEY" "$IV" "$SIGNATURE" "$PUBLIC_SIGNING_KEY" rsa_transport_private_key.pem; do
	if [ ! -f "$file" ]; then
		echo "ERROR: $file is missing"
		echo "ABORTING"
		exit 1
	fi
done
echo "	files exist"

#Reconstructing Manifest
echo "[*] Reconstructing Deployment Manifest"
cat "$ENCRYPTED_PAYLOAD" "$ENCRYPTED_KEY" "$IV" > deployment_manifest.bin

#Authentications
echo "[*] Authenticating Manifest against the Identity Public Key"
set +e
VERIFY_RESULT=$(openssl dgst -sha256 -verify "$PUBLIC_SIGNING_KEY" -signature "$SIGNATURE" deployment_manifest.bin 2>&1) #2>&1 redirects stderr(2) to stdout(1); & is a file descriptor
set -e
if [[ "$VERIFY_RESULT" != *"Verified OK"* ]]; then
	echo "ALERT: SIGNATURE VERIFICATION FAILED"
	echo "[*] Purging corrupted files"
	shred -u deployment_manifest.bin "$ENCRYPTED_PAYLOAD" "$ENCRYPTED_KEY" "$IV" "$SIGNATURE" "$PUBLIC_SIGNING_KEY"
	exit 1
fi
echo "	Signature Verified"

#Decryption
echo "[*] Unwrapping AES Key (RSA-4096)"
openssl pkeyutl -decrypt -inkey rsa_transport_private_key.pem -in "$ENCRYPTED_KEY" -out decrypted_aes_key.txt
echo "[*] Decrypting Payload (AES-256)"
openssl enc -aes-256-cbc -d -K "$(cat decrypted_aes_key.txt)" -iv "$(cat $IV)" -in "$ENCRYPTED_PAYLOAD" -out decrypted_payload.txt
echo

#Memory Sanitization
echo "[*] Sanitizing Environment (Zeroing plaintext keys)"
shred -u decrypted_aes_key.txt	#deallocates and removes the file after overwriting it
shred -u deployment_manifest.bin
echo

echo "==================================================="
echo "   SUCCESS: PAYLOAD AUTHENTICATED AND DECRYPTED"
echo "==================================================="
