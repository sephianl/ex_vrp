{
  pkgs,
  lib,
  config,
  inputs,
  ...
}:

let
  system = "x86_64-linux";
in
{
  process.managers.process-compose.tui.enable = false;
  cachix.enable = false;

  # The Linux release NIF is built with ubuntu-26.04's g++, GCC 15
  # (.github/workflows/precompile.yml). Compilers, and GCC versions, inline the
  # search differently enough to move its speed by several percent, so local runs
  # and the CI A/B build with the same; the Makefile still switches to clang++ for
  # SANITIZE=1. Exported in enterShell because the clang package's setup hook sets
  # CC and CXX after env.
  enterShell = ''
    export CC=gcc CXX=g++
  '';

  languages = {
    elixir = {
      enable = true;
      package = pkgs.beamPackages.elixir_1_20;
    };
  };

  packages =
    with pkgs;
    [
      gnumake
      gcc15 # the major version ubuntu-26.04 builds the release NIF with
      # C++ linting, formatting, and sanitizer support
      clang
      clang-tools # provides clang-format, clang-tidy
      llvm # provides llvm-symbolizer for ASan stack traces
      valgrind
      cppcheck

      go-task
      p7zip # mix bench.lit.fetch unpacks CVRPLib's .7z instance sets
      elan # Lynx checks the laws in Lean with the version lean-toolchain names
    ]
    ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [
      inotify-tools
      perf # for profiling the solver locally; mix bench.speed counts with Valgrind
    ];

  git-hooks.hooks = {
    mix-format = {
      enable = !config.devenv.isTesting;
      name = "mix-format";
      files = ".ex[s]?$";
      entry = "mix format";
    };
    mix-check = {
      enable = !config.devenv.isTesting;
      name = "mix-check";
      entry = "mix check --no-retry";
      pass_filenames = false;
      stages = [ "pre-commit" ];
      files = ".ex[s]?$";
    };

    # Skills cite code by name; a rename on either side breaks them silently
    skill-citations = {
      enable = !config.devenv.isTesting;
      name = "skill-citations";
      entry = "mix run .claude/skills/verify_citations.exs";
      pass_filenames = false;
      stages = [ "pre-commit" ];
      files = "^\\.claude/skills/|\\.(ex|exs|cpp|h)$";
    };

    prettier = {
      enable = !config.devenv.isTesting;
      # `mix usage_rules.sync` writes AGENTS.md's dependency block and .claude/skills, and
      # `mix check` compares them against what it would write.
      excludes = [
        "^\\.claude/"
        "^AGENTS\\.md$"
      ];
    };
    nixfmt.enable = !config.devenv.isTesting;
    clang-format.enable = !config.devenv.isTesting;

    # C++ static analysis (cppcheck + clang-tidy via task)
    cpp-check = {
      enable = !config.devenv.isTesting;
      name = "cpp-check";
      entry = "task cpp:check";
      pass_filenames = false;
      types_or = [
        "c"
        "c++"
      ];
    };

    # AddressSanitizer tests (pre-push, catches heap OOB + use-after-free)
    asan-test = {
      enable = !config.devenv.isTesting;
      name = "asan-test";
      entry = "task test:asan";
      pass_filenames = false;
      stages = [ "pre-push" ];
      types_or = [
        "c"
        "c++"
      ];
    };

    # Valgrind test (pre-push, catches uninitialized reads that ASAN misses)
    valgrind-test = {
      enable = !config.devenv.isTesting;
      name = "valgrind-test";
      entry = "task test:valgrind";
      pass_filenames = false;
      stages = [ "pre-push" ];
      types_or = [
        "c"
        "c++"
      ];
    };
  };
}
