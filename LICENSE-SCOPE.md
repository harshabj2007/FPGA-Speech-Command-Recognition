# Licensing and attribution

Copyright (c) 2026 Harsha B J, to the extent of the author's rights.

## Original implementation — MIT

The [MIT license](LICENSE) applies to original project-owned HDL, firmware, Python, shell and Tcl scripts, constraint source, testbenches, and project-owned generic algorithmic ROM tables, to the extent of the rights the author can grant. Third-party portions and dependencies are excluded. The root MIT license does not apply to the separately licensed documentation and data below.

## Original documentation and experimental data — CC BY 4.0

Except where otherwise identified, the author's original technical documentation (including PDF and LaTeX source), original photographs and diagrams, aggregate experimental data summaries are licensed under [Creative Commons Attribution 4.0 International](https://creativecommons.org/licenses/by/4.0/), to the extent of the author's licensable rights. The [legal code](https://creativecommons.org/licenses/by/4.0/legalcode) governs. Provide appropriate credit, link to the license and indicate modifications. This grant does not waive third-party privacy or other rights, nor does it imply consent to distribute another person's speech-derived data.

Suggested attribution: Harsha B J, *FPGA Speech-Command Recognition for Smart-Home Control* (2026), with a link to the repository and applicable license.

## Generated bitstream and third-party materials

The Vivado-generated diagnostic bitstreams under `fpga/personalized/bitstream/` and `fpga/acquisition/bitstream/` are excluded from the blanket MIT and CC BY grants. Applicable AMD tool, device and IP terms and any rights in embedded material govern its distribution and use. This notice does not grant additional rights in AMD technology or other third-party content. AMD Vivado, Arduino/ESP32 board support, Adafruit libraries, board documentation and other external dependencies retain their respective licenses. See the [FPGA build guide](fpga/README.md), [firmware guide](esp32/README.md) and [data guide](data/README.md).

AI assistance is documented in [the disclosure](Documentation/ai_assistance.txt). The licenses apply only to rights the author actually holds. Academic affiliation does not imply institutional endorsement.

## Experimental use

The project is an experimental coursework prototype. The classifier has no calibrated unknown-speech rejection gate; physical diagnostic verification is limited to the documented personalized pilot. Do not connect actuators. See the report for verification boundaries and limitations. These safety statements are not additional restrictions on the rights granted under MIT or CC BY 4.0.

Personalized recordings, checkpoints, model-dependent ROMs, private feature captures and derived private data are not distributed in the v1.0.0 source snapshot. Historical repository revisions are a separate issue; review their rights and privacy before publishing or retaining them.
