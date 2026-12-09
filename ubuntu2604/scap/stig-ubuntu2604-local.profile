documentation_complete: true

metadata:
    version: V1R6-ubuntu2604-local

reference: https://www.cyber.mil/stigs/downloads

title: 'LOCAL - Ubuntu 24.04 LTS STIG V1R6 rules evaluated on Ubuntu 26.04 (unofficial)'

description: |-
    Unofficial, locally built profile. DISA has not published a STIG for
    Ubuntu 26.04. This selects every rule from the ComplianceAsCode
    Canonical Ubuntu 24.04 LTS STIG V1R6 control file and evaluates it
    against Ubuntu 26.04. Results are a readiness indicator, not an
    authoritative STIG assessment.

selections:
    - stig_ubuntu2404:all
    - sshd_approved_ciphers=legacy
