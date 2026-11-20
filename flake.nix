{
  description = "YAMAI protocol verification environment (Rocq, Quint, TLC, and Z3)";

  inputs = {
    # The unstable branch is used for Linux and Apple Silicon macOS.
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    # nixpkgs 26.11 dropped x86_64-darwin; keep Intel macOS reproducible
    # on the supported 26.05 Darwin branch until its security-support window ends.
    nixpkgsDarwin.url = "github:NixOS/nixpkgs/nixpkgs-26.05-darwin";
  };

  outputs =
    { self, nixpkgs, nixpkgsDarwin }:
    let
      systems = [
        "aarch64-darwin"
        "x86_64-darwin"
        "aarch64-linux"
        "x86_64-linux"
      ];

      forEachSystem =
        f:
        nixpkgs.lib.genAttrs systems (
          system:
          f {
            inherit system;
            pkgs = import (
              if system == "x86_64-darwin" then nixpkgsDarwin else nixpkgs
            ) { inherit system; };
          }
        );

      rocqPackages = pkgs: [ pkgs.rocq-core pkgs.rocqPackages.stdlib ];

      schemaModules = pkgs: pkgs.importNpmLock.buildNodeModules {
        inherit (pkgs) nodejs;
        npmRoot = ./verification/schema;
        derivationArgs = { pname = "yamai-schema-node-modules"; version = "1"; };
      };

      checkerPackages =
        pkgs: let
          quintCli = pkgs.runCommand "quint-cli-${pkgs.quint.version}-yamai" { } ''
            mkdir -p "$out/share/quint"
            ln -s ${pkgs.quint.quint-cli}/share/quint/node_modules "$out/share/quint/node_modules"
            cp -r ${pkgs.quint.quint-cli}/share/quint/dist "$out/share/quint/dist"
            chmod -R u+w "$out/share/quint/dist"
            # Allow a slow JVM startup and preserve backend failure explanations.
            substituteInPlace "$out/share/quint/dist/src/apalache.js" \
              --replace-fail "const GRPC_TIMEOUT_MS = 5000;" "const GRPC_TIMEOUT_MS = 30000;" \
              --replace-fail "const GRPC_MAX_CONNECT_RETRIES = 60;" "const GRPC_MAX_CONNECT_RETRIES = 300;"
            substituteInPlace "$out/share/quint/dist/src/verify.js" \
              --replace-fail "('error', { ...verifying, errors: tlaResult.value.errors })" \
                "(tlaResult.value.explanation, { ...verifying, errors: tlaResult.value.errors })" \
              --replace-fail "('error', { ...verifying, errors: distResult.value.errors })" \
                "(distResult.value.explanation, { ...verifying, errors: distResult.value.errors })"
          '';
          quintRuntime = pkgs.quint.override { buildNpmPackage = _: quintCli; };
          isolatedQuint = pkgs.writeShellScriptBin "quint" ''
            set -eu
            case "''${1-}" in
              verify|compile)
                yamai_has_endpoint=0
                for yamai_arg in "$@"; do
                  case "$yamai_arg" in
                    --server-endpoint|--server-endpoint=*) yamai_has_endpoint=1 ;;
                  esac
                done
                if [ "$yamai_has_endpoint" -eq 0 ]; then
                  yamai_quint_port="$(${pkgs.nodejs}/bin/node -e 'const s = require("node:net").createServer(); s.listen(0, "127.0.0.1", () => { console.log(s.address().port); s.close(); });')"
                  exec ${quintRuntime.out}/bin/quint "$@" --server-endpoint "127.0.0.1:$yamai_quint_port"
                fi
                ;;
            esac
            exec ${quintRuntime.out}/bin/quint "$@"
          '';
        in [
          isolatedQuint
          pkgs.tlaplus.out
          pkgs.jre_headless.out
          pkgs.z3.out
          pkgs.jq.out
        ];
    in
    {
      formatter = forEachSystem ({ pkgs, ... }: pkgs.nixfmt);

      devShells = forEachSystem (
        { pkgs, ... }:
        {
          default = pkgs.mkShell {
            packages = checkerPackages pkgs ++ rocqPackages pkgs ++ [ pkgs.nodejs ];
            NODE_PATH = "${schemaModules pkgs}/node_modules";

            shellHook = ''
              if [ -t 1 ]; then
                echo "YAMAI verification shell: Quint $(quint --version)"
                echo "TLC is available as: $(command -v tlc)"
                echo "Run: quint verify --main yamai_protocol --backend tlc --invariants protocol_invariant verification/quint/yamai_protocol.qnt"
              fi
            '';
          };
        }
      );

      checks = forEachSystem (
        { pkgs, ... }:
        let
          rocqProofCheck = pkgs.runCommand "yamai-rocq-proofs" {
            src = pkgs.lib.fileset.toSource {
              root = ./.;
              fileset = pkgs.lib.fileset.unions [
                ./release-manifest.json ./test-vectors ./verification/official-data.mts
                (pkgs.lib.fileset.fileFilter (f: f.hasExt "v" ||
                  builtins.elem f.name [ "_CoqProject" "check.sh" "vector_cases.mts" ]) ./verification/rocq)
              ];
            };
            nativeBuildInputs = rocqPackages pkgs ++ [ pkgs.nodejs ];
          } ''
            mkdir "$out"
            sh "$src/verification/rocq/check.sh" > "$out/proofs.log" 2>&1 || {
              cat "$out/proofs.log" >&2
              exit 1
            }
          '';
          officialDataCheck = pkgs.runCommand "yamai-official-data" {
            src = pkgs.lib.fileset.toSource {
              root = ./.;
              fileset = pkgs.lib.fileset.unions [
                ./release-manifest.json ./registry ./schemas ./test-vectors
                ./scripts ./docs/yamai-protocol.md ./docs/README.md ./docs/artifacts.md
                ./verification/README.md ./verification/quint/README.md ./verification/official-data.mts
                ./verification/rocq/vector_cases.mts ./verification/schema/tsconfig.json
                (pkgs.lib.fileset.fileFilter (f: f.hasExt "qnt") ./verification/quint)
                (pkgs.lib.fileset.fileFilter (f: f.hasExt "v") ./verification/rocq)
                ./verification/schema/check.mts ./verification/schema/profile-hash.mts ./verification/schema/test.mts
              ];
            };
            nativeBuildInputs = [ pkgs.nodejs ];
            NODE_PATH = "${schemaModules pkgs}/node_modules";
          } ''
            set -eu
            mkdir "$out"
            cp -R "$src" source
            chmod u+w source/verification/schema
            ln -s "$NODE_PATH" source/verification/schema/node_modules
            cd source
            run_check() {
              log="$1"
              shift
              "$@" > "$out/$log.log" 2>&1 || { cat "$out/$log.log" >&2; exit 1; }
            }
            run_check types node verification/schema/node_modules/typescript/bin/tsc -p verification/schema
            run_check official-data node verification/schema/check.mts
            run_check tests node --test scripts/test_render_docs.mts verification/schema/test.mts
          '';

          toolchainCheck = pkgs.runCommand "yamai-quint-toolchain" {
            artifactDependency = officialDataCheck;
            nativeBuildInputs = checkerPackages pkgs;
            tlcSmokeSpec = pkgs.writeText "YAMAI_TLC_Smoke.tla" ''
              ---- MODULE YAMAI_TLC_Smoke ----
              VARIABLE x
              Init == x = 0
              Next == x' = x
              Inv == x = 0
              ====
            '';
            tlcSmokeConfig = pkgs.writeText "YAMAI_TLC_Smoke.cfg" ''
              INIT Init
              NEXT Next
              INVARIANT Inv
            '';
            quintSmokeSpec = pkgs.writeText "YAMAI_Quint_Smoke.qnt" ''
              module YAMAI_Quint_Smoke {
                var x: int
                action init = x' = 0
                action step = x' = x
                val smoke_invariant = x == 0
              }
            '';
          } ''
            set -eu
            mkdir "$out"
            test -d "$artifactDependency"
            quint --version > "$out/quint-version"
            command -v tlc > "$out/tlc-path"
            cp "$tlcSmokeSpec" "$TMPDIR/YAMAI_TLC_Smoke.tla"
            cp "$tlcSmokeConfig" "$TMPDIR/YAMAI_TLC_Smoke.cfg"
            (
              cd "$TMPDIR"
              tlc YAMAI_TLC_Smoke.tla > "$out/tlc-check.log" 2>&1
              if ! quint verify --main YAMAI_Quint_Smoke --backend tlc \
                --invariants smoke_invariant --verbosity 1 "$quintSmokeSpec" \
                > "$out/quint-backend-check.log" 2>&1; then
                cat "$out/quint-backend-check.log" >&2
                exit 1
              fi
            )
            java -version > "$out/java-version" 2>&1
            z3 -version > "$out/z3-version"
          '';

          safetyCheck = pkgs.runCommand "yamai-quint-model" {
            src = ./.;
            toolchainDependency = toolchainCheck;
            nativeBuildInputs = checkerPackages pkgs;
          } ''
            set -eu
            mkdir "$out"
            test -d "$toolchainDependency"

            model_dir="$src/verification/quint"
            if [ ! -d "$model_dir" ]; then
              echo "verification/quint is not present" >&2
              exit 1
            fi

            models="$(find "$model_dir" -maxdepth 1 -type f -name '*.qnt' -print | sort)"
            if [ -z "$models" ]; then
              echo "verification/quint contains no .qnt model" >&2
              exit 1
            fi

            model="$model_dir/yamai_protocol.qnt"
            if [ ! -f "$model" ]; then
              echo "verification/quint/yamai_protocol.qnt is not present" >&2
              exit 1
            fi

            work_dir="$TMPDIR/verification/quint"
            mkdir -p "$work_dir"
            cp "$model_dir"/*.qnt "$work_dir"/
            model="$work_dir/yamai_protocol.qnt"
            cd "$TMPDIR"
            quint verify \
              --main yamai_protocol \
              --backend tlc \
              --invariants protocol_invariant \
              --verbosity 1 \
              "$model" > "$out/quint-verify.log" 2>&1
            echo "$model" > "$out/model"
          '';

          temporalCheck = pkgs.runCommand "yamai-quint-model-temporal" {
            src = ./.;
            safetyDependency = safetyCheck;
            nativeBuildInputs = checkerPackages pkgs;
          } ''
            set -eu
            mkdir "$out"
            test -d "$safetyDependency"

            model_dir="$src/verification/quint"
            if [ ! -d "$model_dir" ]; then
              echo "verification/quint is not present" >&2
              exit 1
            fi

            model="$model_dir/yamai_protocol.qnt"
            if [ ! -f "$model" ]; then
              echo "verification/quint/yamai_protocol.qnt is not present" >&2
              exit 1
            fi

            work_dir="$TMPDIR/verification/quint"
            mkdir -p "$work_dir"
            cp "$model_dir"/*.qnt "$work_dir"/
            model="$work_dir/yamai_protocol.qnt"
            cd "$TMPDIR"
            quint verify \
              --main yamai_protocol \
              --backend tlc \
              --temporal host_seq_bounded,ended_state_is_quiescent,group_resolves_under_weak_fairness,timeout_closes_under_weak_fairness,resume_returns_under_weak_fairness \
              --verbosity 1 \
              "$model" > "$out/quint-verify-temporal.log" 2>&1
            echo "$model" > "$out/model"
          '';

          witnessCheck = pkgs.runCommand "yamai-quint-model-witnesses" {
            src = ./.;
            temporalDependency = temporalCheck;
            nativeBuildInputs = checkerPackages pkgs;
          } ''
            set -eu
            mkdir "$out"
            test -d "$temporalDependency"

            model_dir="$src/verification/quint"
            if [ ! -d "$model_dir" ]; then
              echo "verification/quint is not present" >&2
              exit 1
            fi

            model="$model_dir/yamai_protocol.qnt"
            if [ ! -f "$model" ]; then
              echo "verification/quint/yamai_protocol.qnt is not present" >&2
              exit 1
            fi

            witnesses="witness_request_open witness_group_closed witness_defaulted witness_partial_default witness_late_ack_after_default witness_resumed witness_snapshot"
            work_dir="$TMPDIR/verification/quint"
            mkdir -p "$work_dir"
            cp "$model_dir"/*.qnt "$work_dir"/
            model="$work_dir/yamai_protocol.qnt"
            cd "$TMPDIR"
            quint test "$model" > "$out/quint-tests.log" 2>&1
            witness_log="$out/quint-witness.log"
            quint run \
              --main yamai_protocol \
              --backend rust \
              --invariants protocol_invariant \
              --witnesses $witnesses \
              --max-steps 40 \
              --max-samples 1000 \
              --seed 0x67816c9a00a64203 \
              --verbosity 1 \
              "$model" > "$witness_log" 2>&1

            for witness in $witnesses; do
              if ! grep -Eq "^$witness was witnessed in [1-9][0-9]* trace" "$witness_log"; then
                echo "$witness was not reached by the bounded simulation" >&2
                cat "$witness_log" >&2
                exit 1
              fi
            done

            echo "$model" > "$out/model"
          '';

          extendedParseTypecheckCheck = pkgs.runCommand "yamai-quint-model-extended-parse-typecheck" {
            src = ./.;
            previousDependency = toolchainCheck;
            nativeBuildInputs = checkerPackages pkgs;
          } ''
            set -eu
            mkdir "$out"
            test -d "$previousDependency"

            model_dir="$src/verification/quint"
            model="$model_dir/yamai_protocol_extended.qnt"
            if [ ! -f "$model" ]; then
              echo "verification/quint/yamai_protocol_extended.qnt is not present" >&2
              exit 1
            fi

            work_dir="$TMPDIR/verification/quint-extended"
            mkdir -p "$work_dir"
            cp "$model_dir"/*.qnt "$work_dir"/
            model="$work_dir/yamai_protocol_extended.qnt"
            quint parse "$model" > "$out/quint-parse.log" 2>&1
            quint typecheck "$model" > "$out/quint-typecheck.log" 2>&1
            echo "$model" > "$out/model"
          '';

          extendedSafetyCheck = pkgs.runCommand "yamai-quint-model-extended" {
            src = ./.;
            parseTypecheckDependency = extendedParseTypecheckCheck;
            nativeBuildInputs = checkerPackages pkgs;
          } ''
            set -eu
            mkdir "$out"
            test -d "$parseTypecheckDependency"

            model_dir="$src/verification/quint"
            model="$model_dir/yamai_protocol_extended.qnt"
            if [ ! -f "$model" ]; then
              echo "verification/quint/yamai_protocol_extended.qnt is not present" >&2
              exit 1
            fi

            work_dir="$TMPDIR/verification/quint-extended"
            mkdir -p "$work_dir"
            cp "$model_dir"/*.qnt "$work_dir"/
            model="$work_dir/yamai_protocol_extended.qnt"
            cd "$TMPDIR"
            quint verify \
              --main yamai_protocol_extended \
              --backend tlc \
              --invariants protocol_invariant \
              --max-steps 40 \
              --verbosity 1 \
              "$model" > "$out/quint-verify.log" 2>&1
            echo "$model" > "$out/model"
          '';

          extendedWitnessCheck = pkgs.runCommand "yamai-quint-model-extended-witnesses" {
            src = ./.;
            safetyDependency = extendedSafetyCheck;
            nativeBuildInputs = checkerPackages pkgs;
          } ''
            set -eu
            mkdir "$out"
            test -d "$safetyDependency"

            model_dir="$src/verification/quint"
            model="$model_dir/yamai_protocol_extended.qnt"
            if [ ! -f "$model" ]; then
              echo "verification/quint/yamai_protocol_extended.qnt is not present" >&2
              exit 1
            fi

            witnesses="witness_negotiated_active witness_rejected_version witness_rejected_profile witness_rejected_capability witness_gap witness_duplicate witness_conflict witness_replayed witness_request_group witness_deadline_boundary witness_pending_resume witness_pending_snapshot witness_terminalized_end"
            work_dir="$TMPDIR/verification/quint-extended"
            mkdir -p "$work_dir"
            cp "$model_dir"/*.qnt "$work_dir"/
            model="$work_dir/yamai_protocol_extended.qnt"
            cd "$TMPDIR"
            quint test "$model" > "$out/quint-tests.log" 2>&1
            witness_log="$out/quint-witness.log"
            quint run \
              --main yamai_protocol_extended \
              --backend rust \
              --invariants type_ok host_seq_non_decreasing negotiation_invariant \
              wire_invariant request_invariant resume_snapshot_invariant \
              resume_pending_invariant terminalization_invariant score_conservation \
              --witnesses $witnesses \
              --max-steps 32 \
              --max-samples 2000 \
              --seed 0x7a6d61695f657874 \
              --verbosity 1 \
              "$model" > "$witness_log" 2>&1

            for witness in $witnesses; do
              if ! grep -Eq "^$witness was witnessed in [1-9][0-9]* trace" "$witness_log"; then
                echo "$witness was not reached by the bounded simulation" >&2
                cat "$witness_log" >&2
                exit 1
              fi
            done

            echo "$model" > "$out/model"
          '';

          requestLivenessParseTypecheckCheck = pkgs.runCommand "yamai-quint-request-liveness-parse-typecheck" {
            src = ./.;
            previousDependency = toolchainCheck;
            nativeBuildInputs = checkerPackages pkgs;
          } ''
            set -eu
            mkdir "$out"
            test -d "$previousDependency"

            model_dir="$src/verification/quint"
            model="$model_dir/yamai_request_liveness.qnt"
            if [ ! -f "$model" ]; then
              echo "verification/quint/yamai_request_liveness.qnt is not present" >&2
              exit 1
            fi

            work_dir="$TMPDIR/verification/quint-request-liveness"
            mkdir -p "$work_dir"
            cp "$model_dir"/*.qnt "$work_dir"/
            model="$work_dir/yamai_request_liveness.qnt"
            quint parse "$model" > "$out/quint-parse.log" 2>&1
            quint typecheck "$model" > "$out/quint-typecheck.log" 2>&1
            echo "$model" > "$out/model"
          '';

          requestLivenessSafetyCheck = pkgs.runCommand "yamai-quint-request-liveness" {
            src = ./.;
            parseTypecheckDependency = requestLivenessParseTypecheckCheck;
            nativeBuildInputs = checkerPackages pkgs;
          } ''
            set -eu
            mkdir "$out"
            test -d "$parseTypecheckDependency"

            model_dir="$src/verification/quint"
            model="$model_dir/yamai_request_liveness.qnt"
            if [ ! -f "$model" ]; then
              echo "verification/quint/yamai_request_liveness.qnt is not present" >&2
              exit 1
            fi

            work_dir="$TMPDIR/verification/quint-request-liveness"
            mkdir -p "$work_dir"
            cp "$model_dir"/*.qnt "$work_dir"/
            model="$work_dir/yamai_request_liveness.qnt"
            cd "$TMPDIR"
            quint verify \
              --main yamai_request_liveness \
              --backend tlc \
              --invariants protocol_invariant \
              --max-steps 40 \
              --verbosity 1 \
              "$model" > "$out/quint-verify.log" 2>&1
            echo "$model" > "$out/model"
          '';

          requestLivenessTemporalCheck = pkgs.runCommand "yamai-quint-request-liveness-temporal" {
            src = ./.;
            safetyDependency = requestLivenessSafetyCheck;
            nativeBuildInputs = checkerPackages pkgs;
          } ''
            set -eu
            mkdir "$out"
            test -d "$safetyDependency"

            model_dir="$src/verification/quint"
            model="$model_dir/yamai_request_liveness.qnt"
            if [ ! -f "$model" ]; then
              echo "verification/quint/yamai_request_liveness.qnt is not present" >&2
              exit 1
            fi

            work_dir="$TMPDIR/verification/quint-request-liveness"
            mkdir -p "$work_dir"
            cp "$model_dir"/*.qnt "$work_dir"/
            model="$work_dir/yamai_request_liveness.qnt"
            cd "$TMPDIR"
            quint verify \
              --main yamai_request_liveness \
              --backend tlc \
              --temporal stable_connection_is_preserved,group_resolves_under_stable_connection,timeout_closes_under_stable_connection,late_ack_survives_default_under_stable_connection \
              --max-steps 40 \
              --verbosity 1 \
              "$model" > "$out/quint-verify-temporal.log" 2>&1
            echo "$model" > "$out/model"
          '';

          requestLivenessWitnessCheck = pkgs.runCommand "yamai-quint-request-liveness-witnesses" {
            src = ./.;
            temporalDependency = requestLivenessTemporalCheck;
            nativeBuildInputs = checkerPackages pkgs;
          } ''
            set -eu
            mkdir "$out"
            test -d "$temporalDependency"

            model_dir="$src/verification/quint"
            model="$model_dir/yamai_request_liveness.qnt"
            if [ ! -f "$model" ]; then
              echo "verification/quint/yamai_request_liveness.qnt is not present" >&2
              exit 1
            fi

            witnesses="witness_single_open witness_group_open witness_group_closed witness_timeout_boundary witness_defaulted witness_late_ack_pending witness_late_ack_acked witness_single_resolved witness_group_resolved witness_hora_priority witness_zero_deadline"
            work_dir="$TMPDIR/verification/quint-request-liveness"
            mkdir -p "$work_dir"
            cp "$model_dir"/*.qnt "$work_dir"/
            model="$work_dir/yamai_request_liveness.qnt"
            cd "$TMPDIR"
            quint test "$model" > "$out/quint-tests.log" 2>&1
            witness_log="$out/quint-witness.log"
            quint run \
              --main yamai_request_liveness \
              --backend rust \
              --invariants type_ok host_seq_non_decreasing capacity_invariant \
              request_lifecycle_invariant request_data_invariant protocol_invariant \
              --witnesses $witnesses \
              --max-steps 40 \
              --max-samples 5000 \
              --seed 0x79616d616972910d \
              --verbosity 1 \
              "$model" > "$witness_log" 2>&1

            for witness in $witnesses; do
              if ! grep -Eq "^$witness was witnessed in [1-9][0-9]* trace" "$witness_log"; then
                echo "$witness was not reached by the bounded simulation" >&2
                cat "$witness_log" >&2
                exit 1
              fi
            done

            echo "$model" > "$out/model"
          '';

          resumeDeliveryParseTypecheckCheck = pkgs.runCommand "yamai-quint-resume-delivery-parse-typecheck" {
            src = ./.;
            previousDependency = toolchainCheck;
            nativeBuildInputs = checkerPackages pkgs;
          } ''
            set -eu
            mkdir "$out"
            test -d "$previousDependency"

            model_dir="$src/verification/quint"
            model="$model_dir/yamai_resume_delivery.qnt"
            if [ ! -f "$model" ]; then
              echo "verification/quint/yamai_resume_delivery.qnt is not present" >&2
              exit 1
            fi

            work_dir="$TMPDIR/verification/quint-resume-delivery"
            mkdir -p "$work_dir"
            cp "$model_dir"/*.qnt "$work_dir"/
            model="$work_dir/yamai_resume_delivery.qnt"
            quint parse "$model" > "$out/quint-parse.log" 2>&1
            quint typecheck "$model" > "$out/quint-typecheck.log" 2>&1
            echo "$model" > "$out/model"
          '';

          resumeDeliverySafetyCheck = pkgs.runCommand "yamai-quint-resume-delivery" {
            src = ./.;
            parseTypecheckDependency = resumeDeliveryParseTypecheckCheck;
            nativeBuildInputs = checkerPackages pkgs;
          } ''
            set -eu
            mkdir "$out"
            test -d "$parseTypecheckDependency"

            model_dir="$src/verification/quint"
            model="$model_dir/yamai_resume_delivery.qnt"
            if [ ! -f "$model" ]; then
              echo "verification/quint/yamai_resume_delivery.qnt is not present" >&2
              exit 1
            fi

            work_dir="$TMPDIR/verification/quint-resume-delivery"
            mkdir -p "$work_dir"
            cp "$model_dir"/*.qnt "$work_dir"/
            model="$work_dir/yamai_resume_delivery.qnt"
            cd "$TMPDIR"
            quint verify \
              --main yamai_resume_delivery \
              --backend tlc \
              --invariants type_ok host_seq_non_decreasing backlog_invariant \
              gap_invariant request_invariant pending_saved_invariant \
              disconnected_internal_invariant protocol_invariant \
              --max-steps 24 \
              --verbosity 1 \
              "$model" > "$out/quint-verify.log" 2>&1
            echo "$model" > "$out/model"
          '';

          resumeDeliveryTemporalCheck = pkgs.runCommand "yamai-quint-resume-delivery-temporal" {
            src = ./.;
            safetyDependency = resumeDeliverySafetyCheck;
            nativeBuildInputs = checkerPackages pkgs;
          } ''
            set -eu
            mkdir "$out"
            test -d "$safetyDependency"

            model_dir="$src/verification/quint"
            model="$model_dir/yamai_resume_delivery.qnt"
            if [ ! -f "$model" ]; then
              echo "verification/quint/yamai_resume_delivery.qnt is not present" >&2
              exit 1
            fi

            work_dir="$TMPDIR/verification/quint-resume-delivery"
            mkdir -p "$work_dir"
            cp "$model_dir"/*.qnt "$work_dir"/
            model="$work_dir/yamai_resume_delivery.qnt"
            cd "$TMPDIR"
            quint verify \
              --main yamai_resume_delivery \
              --backend tlc \
              --temporal internal_terminalization_under_fairness,gap_replay_under_eventual_stable_connection,pending_delivery_under_eventual_stable_connection \
              --max-steps 24 \
              --verbosity 1 \
              "$model" > "$out/quint-verify-temporal.log" 2>&1
            echo "$model" > "$out/model"
          '';

          resumeDeliveryWitnessCheck = pkgs.runCommand "yamai-quint-resume-delivery-witnesses" {
            src = ./.;
            temporalDependency = resumeDeliveryTemporalCheck;
            nativeBuildInputs = checkerPackages pkgs;
          } ''
            set -eu
            mkdir "$out"
            test -d "$temporalDependency"

            model_dir="$src/verification/quint"
            model="$model_dir/yamai_resume_delivery.qnt"
            if [ ! -f "$model" ]; then
              echo "verification/quint/yamai_resume_delivery.qnt is not present" >&2
              exit 1
            fi

            witnesses="witness_disconnect_default witness_disconnect_resolve witness_reconnect_replay witness_snapshot_replacement witness_gap_recovery"
            work_dir="$TMPDIR/verification/quint-resume-delivery"
            mkdir -p "$work_dir"
            cp "$model_dir"/*.qnt "$work_dir"/
            model="$work_dir/yamai_resume_delivery.qnt"
            cd "$TMPDIR"
            quint test "$model" > "$out/quint-tests.log" 2>&1
            witness_log="$out/quint-witness.log"
            quint run \
              --main yamai_resume_delivery \
              --backend rust \
              --invariants type_ok host_seq_non_decreasing backlog_invariant \
              gap_invariant request_invariant pending_saved_invariant \
              disconnected_internal_invariant protocol_invariant \
              --witnesses $witnesses \
              --max-steps 24 \
              --max-samples 5000 \
              --seed 0x7a6d61695f726573 \
              --verbosity 1 \
              "$model" > "$witness_log" 2>&1

            for witness in $witnesses; do
              if ! grep -Eq "^$witness was witnessed in [1-9][0-9]* trace" "$witness_log"; then
                echo "$witness was not reached by the bounded simulation" >&2
                cat "$witness_log" >&2
                exit 1
              fi
            done

            echo "$model" > "$out/model"
          '';
          sessionLedgerCheck = pkgs.runCommand "yamai-quint-session-ledgers" {
            src = ./.;
            toolchainDependency = toolchainCheck;
            nativeBuildInputs = checkerPackages pkgs;
          } ''
            set -eu
            mkdir "$out"
            test -d "$toolchainDependency"
            cp "$src/verification/quint/yamai_session_ledgers.qnt" "$TMPDIR/"
            cd "$TMPDIR"
            model="yamai_session_ledgers.qnt"
            quint typecheck "$model" > "$out/quint-typecheck.log" 2>&1
            quint verify --backend tlc --invariants protocol_invariant \
              --verbosity 1 "$model" > "$out/quint-verify.log" 2>&1
            quint test "$model" > "$out/quint-tests.log" 2>&1
            quint run --invariants protocol_invariant --witnesses witness_complete \
              --max-steps 40 --max-samples 100 --seed 0x79616d616936 \
              --verbosity 1 "$model" > "$out/quint-witness.log" 2>&1
            if ! grep -Eq '^witness_complete was witnessed in [1-9][0-9]* trace' "$out/quint-witness.log"; then
              cat "$out/quint-witness.log" >&2
              exit 1
            fi
          '';
          detachedSeatCheck = pkgs.runCommand "yamai-quint-detached-seats" {
            src = ./.;
            toolchainDependency = toolchainCheck;
            nativeBuildInputs = checkerPackages pkgs;
          } ''
            set -eu
            mkdir "$out"
            test -d "$toolchainDependency"
            cp "$src/verification/quint/yamai_detached_seats.qnt" "$TMPDIR/"
            cd "$TMPDIR"
            model="yamai_detached_seats.qnt"
            quint parse "$model" > "$out/quint-parse.log" 2>&1
            quint typecheck "$model" > "$out/quint-typecheck.log" 2>&1
            quint verify --backend tlc --invariants protocol_invariant \
              --verbosity 1 "$model" > "$out/quint-verify.log" 2>&1
            quint verify --backend tlc --temporal detached_seat_does_not_block_progress \
              --verbosity 1 "$model" > "$out/quint-temporal.log" 2>&1
            quint test "$model" > "$out/quint-tests.log" 2>&1
            quint test --backend rust "$model" > "$out/quint-rust-tests.log" 2>&1
            witnesses="witness_closed_prestart witness_closed_open witness_closed_selected witness_future_group witness_two_future_decisions"
            quint run --backend rust --invariants protocol_invariant --witnesses $witnesses \
              --max-steps 70 --max-samples 1000 --seed 20261001 \
              --verbosity 1 "$model" > "$out/quint-witness.log" 2>&1
            for witness in $witnesses; do
              if ! grep -Eq "^$witness was witnessed in [1-9][0-9]* trace" "$out/quint-witness.log"; then
                cat "$out/quint-witness.log" >&2
                exit 1
              fi
            done
          '';
        in
        {
          quint-toolchain = toolchainCheck;
          rocq-proofs = rocqProofCheck;
          official-data = officialDataCheck;
          quint-model = safetyCheck;
          quint-model-temporal = temporalCheck;
          quint-model-witnesses = witnessCheck;
          quint-model-extended-parse-typecheck = extendedParseTypecheckCheck;
          quint-model-extended = extendedSafetyCheck;
          quint-model-extended-witnesses = extendedWitnessCheck;
          quint-request-liveness-parse-typecheck = requestLivenessParseTypecheckCheck;
          quint-request-liveness = requestLivenessSafetyCheck;
          quint-request-liveness-temporal = requestLivenessTemporalCheck;
          quint-request-liveness-witnesses = requestLivenessWitnessCheck;
          quint-resume-delivery-parse-typecheck = resumeDeliveryParseTypecheckCheck;
          quint-resume-delivery = resumeDeliverySafetyCheck;
          quint-resume-delivery-temporal = resumeDeliveryTemporalCheck;
          quint-resume-delivery-witnesses = resumeDeliveryWitnessCheck;
          quint-session-ledgers = sessionLedgerCheck;
          quint-detached-seats = detachedSeatCheck;
        }
      );
    };
}
