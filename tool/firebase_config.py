"""يستخرج firebase/config.json من ملفي مشروع Firebase.

python3 tool/firebase_config.py google-services.json [GoogleService-Info.plist]

دون ملف iOS: يعمل ربط الأجهزة في نسخة Android فقط.
"""
import json
import pathlib
import plistlib
import sys

APP_ID = "ps.pharmaflow.pharmaflow"
android = json.loads(pathlib.Path(sys.argv[1]).read_text())
ios = (
    plistlib.loads(pathlib.Path(sys.argv[2]).read_bytes())
    if len(sys.argv) > 2
    else None
)
info = android["project_info"]
client = next(
    (
        c
        for c in android["client"]
        if c["client_info"]["android_client_info"]["package_name"] == APP_ID
    ),
    None,
)
if client is None or (ios and ios["BUNDLE_ID"] != APP_ID):
    sys.exit(f"اسم التطبيق في Firebase يجب أن يكون {APP_ID}")
if ios and ios["PROJECT_ID"] != info["project_id"]:
    sys.exit("الملفان من مشروعين مختلفين")
out = {
    "FIREBASE_PROJECT_ID": info["project_id"],
    "FIREBASE_SENDER_ID": info["project_number"],
    "FIREBASE_ANDROID_API_KEY": client["api_key"][0]["current_key"],
    "FIREBASE_ANDROID_APP_ID": client["client_info"]["mobilesdk_app_id"],
}
if ios:
    out["FIREBASE_IOS_API_KEY"] = ios["API_KEY"]
    out["FIREBASE_IOS_APP_ID"] = ios["GOOGLE_APP_ID"]
target = pathlib.Path(__file__).parent.parent / "firebase" / "config.json"
target.write_text(json.dumps(out, indent=2) + "\n")
print(target)
