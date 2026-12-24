#!/usr/bin/env bash
set -euo pipefail
flags="-Xmx5g -XX:+UseParallelGC -XX:MetaspaceSize=768m -XX:TieredStopAtLevel=1 -XX:ReservedCodeCacheSize=320m -Dfile.encoding=UTF-8"
sh ./gradlew --no-daemon --no-build-cache --configuration-cache --parallel -Pkotlin.compiler.execution.strategy=in-process "-Dorg.gradle.jvmargs=${flags}" "$@"
