import sys
spec, platform, bundle = sys.argv[1:]
text = open(spec).read()
extra = f"""  CineJoyUITests:
    type: bundle.ui-testing
    platform: {platform}
    sources:
      - path: UITests
    dependencies:
      - target: CineJoy
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: {bundle}.uitests
        GENERATE_INFOPLIST_FILE: "YES"
        SWIFT_VERSION: "5.0"
        TEST_TARGET_NAME: CineJoy
        CODE_SIGN_IDENTITY: "-"
schemes:
  CineJoy:
    build:
      targets:
        CineJoy: all
        CineJoyUITests: [test]
    test:
      config: Debug
      targets:
        - CineJoyUITests
"""
start = text.index("    schemes:")
open(spec, "w").write(text[:start] + extra)
