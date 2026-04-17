"""Repository rule that builds GNU Make from source."""

_VERSION = "4.4.1"
_SHA256 = "dd16fb1d67bfab79a72f5e8390735c49e3e8e70b4945a15ab1f81ddb78658fb3"

def _gnumake_impl(repository_ctx):
    repository_ctx.download_and_extract(
        url = [
            "https://ftp.gnu.org/gnu/make/make-{version}.tar.gz".format(version = _VERSION),
            "https://ftpmirror.gnu.org/make/make-{version}.tar.gz".format(version = _VERSION),
            "https://mirrors.kernel.org/gnu/make/make-{version}.tar.gz".format(version = _VERSION),
            "https://mirror.freedif.org/GNU/make/make-{version}.tar.gz".format(version = _VERSION),
        ],
        sha256 = _SHA256,
        stripPrefix = "make-{version}".format(version = _VERSION),
    )

    # Build hermetically if a cc is provided, else fall back to system cc.
    # The resulting `make` binary becomes an input to every orfs_run /
    # orfs_flow action, so any host-compiler drift kills Bazel remote
    # cache hits for the entire synthesis pipeline.
    env = {}
    if repository_ctx.attr.cc:
        cc = repository_ctx.path(repository_ctx.attr.cc).realpath
        env["CC"] = str(cc)
        cflags = []
        if repository_ctx.attr.sysroot:
            # sysroot attr points to any anchor file at the sysroot root
            # (typically its BUILD.bazel). Take its parent as the sysroot.
            anchor = repository_ctx.path(repository_ctx.attr.sysroot).realpath
            cflags.append("--sysroot=" + str(anchor.dirname))
        cflags += repository_ctx.attr.cflags
        if cflags:
            env["CFLAGS"] = " ".join(cflags)

    # Configure (generates config.h and build.sh)
    result = repository_ctx.execute(
        ["./configure", "--without-guile", "--disable-nls"],
        timeout = 120,
        environment = env,
    )
    if result.return_code != 0:
        fail("GNU Make configure failed:\n" + result.stderr)

    # Bootstrap build — compiles make using only the C compiler, no
    # pre-existing make binary required.
    result = repository_ctx.execute(
        ["sh", "build.sh"],
        timeout = 120,
        environment = env,
    )
    if result.return_code != 0:
        fail("GNU Make bootstrap build failed:\n" + result.stderr)

    repository_ctx.file("BUILD.bazel", """\
exports_files(
    ["make"],
    visibility = ["//visibility:public"],
)
""")

gnumake = repository_rule(
    implementation = _gnumake_impl,
    attrs = {
        "cc": attr.label(
            doc = "Optional C compiler to use instead of system `cc`. Set " +
                  "this to a hermetic toolchain binary (e.g. prebuilt Clang) " +
                  "to make the resulting `make` binary byte-identical across " +
                  "machines, which is required for Bazel remote cache hits " +
                  "on downstream actions that take `make` as an input.",
            mandatory = False,
            executable = True,
            cfg = "exec",
            allow_single_file = True,
        ),
        "sysroot": attr.label(
            doc = "Optional sysroot anchor file — any file at the sysroot " +
                  "root (typically its BUILD.bazel). The anchor's parent " +
                  "directory is passed to the compiler as --sysroot. Use " +
                  "together with `cc` for a fully hermetic build that does " +
                  "not depend on host system headers/libs.",
            mandatory = False,
            allow_single_file = True,
        ),
        "cflags": attr.string_list(
            doc = "Additional CFLAGS to pass to the compiler. Only applied " +
                  "when `cc` is set.",
            default = [],
        ),
    },
    doc = ("Downloads and bootstraps GNU Make {version} from source. " +
           "When `cc` is not set, uses the host `cc`, which makes the " +
           "output non-deterministic across machines.").format(version = _VERSION),
)
