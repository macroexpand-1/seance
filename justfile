set shell := ["bash", "-euo", "pipefail", "-c"]

# Exported because test/check.lisp runs the leaf recipes in a child `just`,
# which sees an override such as `just SLY_DIR=/path/to/sly test` only through
# the environment.
export EMACS := env("EMACS", "emacs")
export SBCL := env("SBCL", "sbcl")

doom_repos := home_directory() / ".config/emacs/.local/straight/repos"
doom_legacy_repos := home_directory() / ".emacs.d/.local/straight/repos"
straight_repos := home_directory() / ".emacs.d/straight/repos"

# Where sly's elisp lives. Override if yours is elsewhere:
#   just SLY_DIR=/path/to/sly test
export SLY_DIR := env("SLY_DIR",
    if path_exists(doom_repos / "sly") == "true" { doom_repos / "sly" }
    else if path_exists(doom_legacy_repos / "sly") == "true" { doom_legacy_repos / "sly" }
    else if path_exists(straight_repos / "sly") == "true" { straight_repos / "sly" }
    else { "" })

# Where gptel's elisp lives. Optional: gptel is a soft dependency, and without
# it the tests that need it skip rather than fail. Set it to exercise them:
#   just GPTEL_DIR=/path/to/gptel test
export GPTEL_DIR := env("GPTEL_DIR",
    if path_exists(doom_repos / "gptel") == "true" { doom_repos / "gptel" }
    else if path_exists(doom_legacy_repos / "gptel") == "true" { doom_legacy_repos / "gptel" }
    else if path_exists(straight_repos / "gptel") == "true" { straight_repos / "gptel" }
    else { "" })

gptel_load := if GPTEL_DIR == "" { "" } else { '-L "' + GPTEL_DIR + '"' }

# Where package-lint lives, for `just lint` only.
export PACKAGE_LINT_DIR := env("PACKAGE_LINT_DIR",
    if path_exists(doom_repos / "package-lint") == "true" { doom_repos / "package-lint" }
    else if path_exists(doom_legacy_repos / "package-lint") == "true" { doom_legacy_repos / "package-lint" }
    else if path_exists(straight_repos / "package-lint") == "true" { straight_repos / "package-lint" }
    else { "" })

default:
    @just --list

# Every check a push must pass: test-lisp, compile and test-elisp, each with a
# deadline. CI and the pre-push hook run the same file.
[doc("Every check a push must pass, each with a deadline")]
test:
    {{ SBCL }} --non-interactive --load test/check.lisp

[doc("Image side: image-context, callers/callees, the conditions ring")]
test-lisp:
    {{ SBCL }} --dynamic-space-size 2048 --script test/run-tests.lisp

# Emacs side: capture, assemble, and both transports' argument handling.
# Needs sly on the load-path.
#
# load-prefer-newer, because `load' otherwise takes a stale .elc over a newer
# .el and only warns about it, which quietly tests the code you had before
# your last edit. `just compile` leaves those .elc files lying around, so this
# is the normal state, not a corner case.
[doc("Emacs side: capture, assemble, and both transports' argument handling")]
test-elisp: guard-sly
    {{ EMACS }} -Q --batch \
      --eval '(setq load-prefer-newer t)' \
      -L . -L test -L "{{ SLY_DIR }}" -L "{{ SLY_DIR }}/lib" {{ gptel_load }} \
      -l test/seance-test.el \
      -l test/seance-claude-test.el \
      -l test/seance-gptel-test.el \
      -f ert-run-tests-batch-and-exit

# Byte-compile every package; warnings are failures. Core first.
# gptel goes on the load-path when we have it, so the compiler can actually
# see its symbols: that is what turns "you wrote an obsolete variable name"
# from a runtime surprise into a build failure.
[doc("Byte-compile every package; warnings are failures")]
compile: guard-sly
    {{ EMACS }} -Q --batch \
      -L . -L "{{ SLY_DIR }}" -L "{{ SLY_DIR }}/lib" {{ gptel_load }} \
      --eval '(setq load-prefer-newer t byte-compile-error-on-warn t)' \
      -f batch-byte-compile seance.el seance-claude.el seance-gptel.el

# package-lint and checkdoc; any complaint fails. Fetches the GNU and NonGNU
# ELPA indexes, because package-lint checks that every dependency installs.
[doc("package-lint and checkdoc; any complaint fails")]
lint:
    @test -n "{{ PACKAGE_LINT_DIR }}" || { \
      echo "PACKAGE_LINT_DIR is unset and package-lint was not found. Try: just PACKAGE_LINT_DIR=/path/to/package-lint lint"; \
      exit 1; }
    {{ EMACS }} -Q --batch -L "{{ PACKAGE_LINT_DIR }}" -l test/lint.el

[private]
guard-sly:
    @test -n "{{ SLY_DIR }}" || { \
      echo "SLY_DIR is unset and sly was not found. Try: just SLY_DIR=/path/to/sly test"; \
      exit 1; }

# run-tests.lisp compiles the fixture into a scratch dir under the system
# temporary directory, not next to the source, so that is where the fasls are.
[doc("Remove the .elc files and the test fasls")]
clean:
    rm -f *.elc test/*.elc
    rm -rf "${TMPDIR:-/tmp}/seance-test-build"
