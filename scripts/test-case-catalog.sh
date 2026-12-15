#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p build/ModuleCache
xcrun swiftc -parse-as-library \
  -module-cache-path build/ModuleCache \
  Cubelyze/AnalysisModels.swift Cubelyze/CaseCatalog.swift Tests/CaseCatalogChecks.swift \
  -o build/case-catalog-checks
build/case-catalog-checks
