"""Tests for the Sigstore verification in add_cpython.py

Run with `python -m unittest` in this directory.
"""
import pathlib
import tempfile
import unittest
import unittest.mock

import add_cpython

SHA256_XZ = "700b6544c39dab58dcde2d9358e77a3408995aa1bf9fa6eb51105432fe4e6335"
SHA256_TGZ = "f5ef0f2eee3292c1f4bc08318f5325fa1fbb050d1f1182ec44f261492281a1c4"
BUILD_SCRIPT = f"""\
install_package "readline-8.3" "https://ftpmirror.gnu.org/readline/readline-8.3.tar.gz#fe5383204467828cd495ee8d1d3c037a7eba1389c22bc6a041f627976f9061cc" mac_readline --if has_broken_mac_readline
if has_tar_xz_support; then
    install_package "Python-3.14.11" "https://www.python.org/ftp/python/3.14.11/Python-3.14.11.tar.xz#{SHA256_XZ}" standard verify_py314 copy_python_gdb ensurepip
else
    install_package "Python-3.14.11" "https://mirror.example.org/Python-3.14.11.tgz#{SHA256_TGZ}" standard verify_py314 copy_python_gdb ensurepip
fi
"""


class SigstoreTests(unittest.TestCase):
    def setUp(self):
        tmpdir = tempfile.TemporaryDirectory()
        self.addCleanup(tmpdir.cleanup)
        self.out_dir = pathlib.Path(tmpdir.name)
        patchers = [
            unittest.mock.patch.object(add_cpython, "OUT_DIR", self.out_dir),
            unittest.mock.patch.object(add_cpython.Requests, "get",
                                       return_value=unittest.mock.Mock(content=b"{}")),
            unittest.mock.patch("subprocess.check_call"),
        ]
        _, self.get, self.check_call = [patcher.start() for patcher in patchers]
        for patcher in patchers:
            self.addCleanup(patcher.stop)

    def verify(self, version_name, script):
        (self.out_dir / version_name).write_text(script)
        add_cpython.verify_definition(version_name)

    def test_every_tarball_is_verified(self):
        self.verify("3.14.11", BUILD_SCRIPT)
        self.assertEqual([call.args[0] for call in self.get.call_args_list], [
            "https://www.python.org/ftp/python/3.14.11/Python-3.14.11.tar.xz.sigstore",
            "https://mirror.example.org/Python-3.14.11.tgz.sigstore",
        ])
        commands = [call.args[0] for call in self.check_call.call_args_list]
        self.assertEqual([(c[c.index("--cert-identity") + 1], c[-1]) for c in commands], [
            ("hugo@python.org", "sha256:" + SHA256_XZ),
            ("hugo@python.org", "sha256:" + SHA256_TGZ),
        ])

    def test_unsigned_releases_are_skipped(self):
        self.verify("3.10.6", BUILD_SCRIPT.replace("3.14.11", "3.10.6"))
        self.verify("3.2.6", BUILD_SCRIPT.replace("3.14.11", "3.2.6"))
        self.get.assert_not_called()
        self.check_call.assert_not_called()

    def test_series_without_release_manager(self):
        with self.assertRaises(KeyError):
            self.verify("3.18.0a1", BUILD_SCRIPT.replace("3.14.11", "3.18.0a1"))

    def test_not_a_release_script(self):
        with self.assertRaisesRegex(ValueError, "not a CPython release script"):
            self.verify("3.14-dev", 'install_git "Python-3.14-dev" "https://github.com/python/cpython" 3.14'
                                    ' standard verify_py314 copy_python_gdb ensurepip\n')


if __name__ == "__main__":
    unittest.main()
