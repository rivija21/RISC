This directory contains the ZiCsr super-scalar processor with 64 RAT (register alias table) \& 32 physical registers. This was not in my list when I started implementing the original system. Somehow I came across the MicroBlaze processor by AMD and while reading through some papers I got this idea of an Out of Order (OOO) execution pipeline. OOO pipeline which, I never learnt in the EN2031 module, was very pedagogical, and in the future during my leisure times I will be optimizing this system furthermore. 



The systems needs few updates:

&#x09;1. A hierarchical memory

Currently I have only included (ideal) single cycle synchronous DPI-C memories. We can model OoO memory ordering (LQ/SQ, forwarding, replay). But hierarchical caches would be more fun. 



&#x09;2.



