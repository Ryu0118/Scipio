import glob, json, sys
for f in sorted(glob.glob(sys.argv[1] + "/*.pif")):
    state = json.load(open(f[:-4] + ".state"))["object"].get("prebuilts", [])
    print("saved prebuilts:", [(p["identity"], p["version"]) for p in state])
    for o in json.load(open(f)):
        c = o["contents"]
        if o["type"] == "target" and c["name"] in ("SharedSupport", "Runtime", "HostSupport", "Declarations", "Client"):
            for b in c["buildConfigurations"][:1]:
                print("  ", c["name"], c["guid"], b["buildSettings"].get("SUPPORTED_PLATFORMS"))
