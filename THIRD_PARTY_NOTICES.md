# Third-party notices

HeadLink vendors header-only C++ code in `Vendor/karabiner/include` to talk to
Karabiner-DriverKit-VirtualHIDDevice. Each component keeps its own license:

| Component | Path | License | License text |
| --- | --- | --- | --- |
| Karabiner-DriverKit-VirtualHIDDevice client, pqrs libraries | `pqrs/` | Public domain (Unlicense) | `Vendor/karabiner/LICENSE-Karabiner-DriverKit-VirtualHIDDevice.md` |
| Asio (Christopher M. Kohlhoff) | `asio/`, `asio.hpp` | Boost Software License 1.0 | `Vendor/karabiner/licenses/BSL-1.0-asio-boost-ut.txt` |
| Boost.UT (Kris Jusiak) | `boost/` | Boost Software License 1.0 | `Vendor/karabiner/licenses/BSL-1.0-asio-boost-ut.txt` |
| Guidelines Support Library (Microsoft) | `gsl/` | MIT | `Vendor/karabiner/licenses/MIT-gsl.txt` |
| JSON for Modern C++ (Niels Lohmann) | `nlohmann/` | MIT | `Vendor/karabiner/licenses/MIT-nlohmann-json.txt` |
| nod (Fredrik Berggren) | `nod/` | MIT | `Vendor/karabiner/licenses/MIT-nod.txt` |
| spdlog (Gabi Melman) | `spdlog/` | MIT | `Vendor/karabiner/licenses/MIT-spdlog.txt` |
| {fmt} bundled in spdlog (Victor Zverovich) | `spdlog/fmt/bundled/` | MIT | `Vendor/karabiner/include/spdlog/fmt/bundled/fmt.license.rst` |
| type_safe (Jonathan Müller) | `type_safe/` | MIT | `Vendor/karabiner/licenses/MIT-type_safe.txt` |
| debug_assert (Jonathan Müller) | `debug_assert.hpp` | zlib | in the file header |

HeadLink itself is MIT licensed (see `LICENSE`).
