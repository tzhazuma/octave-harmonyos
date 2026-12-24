#!/usr/bin/env python3
"""Sign and verify an OpenHarmony .hap offline using hap-sign-tool.jar and public OpenHarmony debug materials."""
import argparse
import json
import shutil
import subprocess
import time
import uuid
from pathlib import Path


def run_java(jar, args, label):
    cmd = ["java", "-jar", jar, label] + args
    p = subprocess.run(cmd, capture_output=True, text=True, timeout=180)
    out = (p.stdout or "") + (p.stderr or "")
    print(f"[{label}] rc={p.returncode} :: {out[-400:].strip()}", flush=True)
    if p.returncode != 0 or "ERROR -" in out or "Exception" in out:
        raise RuntimeError(f"{label} failed: {out[-800:]}")
    return out


def main():
    here = Path(__file__).resolve().parent
    default_mat = here.parent / "signing"
    ap = argparse.ArgumentParser()
    ap.add_argument("--unsigned", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--bundle", required=True)
    ap.add_argument("--version-name", default="1.0.0")
    ap.add_argument("--version-code", type=int, default=1)
    ap.add_argument("--min-api", default="12")
    ap.add_argument("--materials", default=str(default_mat))
    ap.add_argument("--jar", required=True, help="path to hap-sign-tool.jar")
    ap.add_argument("--work", required=True)
    a = ap.parse_args()

    mat = Path(a.materials)
    jar = a.jar
    work = Path(a.work)
    work.mkdir(parents=True, exist_ok=True)
    ks = work / "ks.p12"
    shutil.copy2(mat / "OpenHarmony.p12", ks)

    alias = "oh-app1-key-v1"
    run_java(jar, [
        "-keyAlias", alias, "-keyPwd", "123456",
        "-keyAlg", "ECC", "-keySize", "NIST-P-256",
        "-keystoreFile", str(ks), "-keystorePwd", "123456",
    ], "generate-keypair")

    app_cert = work / "app1.pem"
    run_java(jar, [
        "-keyAlias", alias, "-keyPwd", "123456",
        "-issuer", "C=CN,O=OpenHarmony,OU=OpenHarmony Team,CN= OpenHarmony Application CA",
        "-issuerKeyAlias", "openharmony application ca", "-issuerKeyPwd", "123456",
        "-subject", "C=CN,O=OpenHarmony,OU=OpenHarmony Team,CN=OpenHarmony Application Release",
        "-validity", "3650", "-signAlg", "SHA256withECDSA",
        "-rootCaCertFile", str(mat / "rootCA.cer"),
        "-subCaCertFile", str(mat / "subCA.cer"),
        "-keystoreFile", str(ks), "-keystorePwd", "123456",
        "-outForm", "certChain", "-outFile", str(app_cert),
    ], "generate-app-cert")

    profile = json.loads((mat / "UnsgnedReleasedProfileTemplate.json").read_text())
    now = int(time.time())
    profile["version-name"] = a.version_name
    profile["version-code"] = a.version_code
    profile["uuid"] = str(uuid.uuid4())
    profile["validity"] = {"not-before": now - 3600, "not-after": now + 10 * 365 * 86400}
    profile["bundle-info"]["bundle-name"] = a.bundle
    cert_txt = app_cert.read_text()
    profile["bundle-info"]["distribution-certificate"] = cert_txt.split("-----END CERTIFICATE-----")[0] + "-----END CERTIFICATE-----\n"

    prof_json = work / "profile.json"
    prof_json.write_text(json.dumps(profile, indent=2))
    signed_prof = work / "signed-profile.p7b"

    run_java(jar, [
        "-mode", "localSign", "-keyAlias", "openharmony application profile release",
        "-keyPwd", "123456", "-signAlg", "SHA256withECDSA",
        "-profileCertFile", str(mat / "OpenHarmonyProfileRelease.pem"),
        "-inFile", str(prof_json), "-keystoreFile", str(ks),
        "-keystorePwd", "123456", "-outFile", str(signed_prof),
    ], "sign-profile")
    run_java(jar, ["-inFile", str(signed_prof), "-outFile", str(work / "verify-profile.json")], "verify-profile")

    out_hap = Path(a.out)
    out_hap.parent.mkdir(parents=True, exist_ok=True)
    run_java(jar, [
        "-mode", "localSign", "-keyAlias", alias, "-keyPwd", "123456",
        "-appCertFile", str(app_cert), "-profileFile", str(signed_prof),
        "-inFile", a.unsigned, "-signAlg", "SHA256withECDSA",
        "-keystoreFile", str(ks), "-keystorePwd", "123456",
        "-compatibleVersion", str(a.min_api),
        "-outFile", str(out_hap),
    ], "sign-app")
    run_java(jar, ["-inFile", str(out_hap), "-outCertChain", str(work / "verify-chain.cer"), "-outProfile", str(work / "verify-profile-out.p7b")], "verify-app")
    print(f"SIGNED_AND_VERIFIED_OK {out_hap} {out_hap.stat().st_size}", flush=True)


if __name__ == "__main__":
    main()
