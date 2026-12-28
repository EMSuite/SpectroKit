//
//  EELSEdgeTableData.swift
//  Role: the 503 edges of exSpy 0.3.2's element database (from the Gatan EELS atlas, eels.info/atlas), in its order. Written by
//        tools/eels-proposer/edge_table.py; do not edit. One line per element: shell, onset in eV, M(ajor) or m(inor), and the shape at the
//        onset (p sharp peak, a abrupt, d delayed maximum, u not stated).
//

enum EELSEdgeTableData {
    static let count = 503
    static let text = """
        Ru: M5 279 M d; M4 279 M d; M3 461 m p; M2 483 m p
        Re: M5 1883 M d; M4 1949 M d
        Ra: L3 15444 M u; M4 3248 M u; M5 3105 M u; N6 299 M u; N7 299 M u; O4 67 M u; O5 67 M u; L1 19237 m u; L2 18484 m u; M1 4822 m u; M2 4490 m u; M3 3792 m u; N1 1208 m u; N2 1058 m u; N3 879 m u; N4 636 m u; N5 603 m u; O1 254 m u; O2 254 m u; O3 153 m u
        Rb: M2 247 m p; M5 110 M d; M4 110 M d; L2 1864 M p; L3 1804 M p; M3 238 m p; L1 2065 m a
        Rn: L3 14619 M u; M4 3022 M u; M5 2892 M u; L1 18049 m u; L2 17337 m u; M1 4482 m u; M2 4159 m u; M3 3538 m u; N1 1097 m u; N2 929 m u; N3 768 m u; N4 567 m u
        Rh: M5 308 M d; M4 312 M d; M3 496 m p; M2 521 m p
        H: K 13.598 M a
        He: K 24.587 M a
        Be: K 111 M a
        Ba: M5 781 M p; M4 796 M p; M3 1062 m u; M2 1137 m u; N4 90 M d; N5 90 M d
        Bi: M5 2580 M d; M4 2688 M d
        Br: L2 1596 M d; L3 1550 M d; L1 1782 m a
        P: K 2146 M a; L2,3 132 M p; L1 189 m a
        Os: M5 1960 M d; M4 2031 M d
        Ge: L2 1248 M d; L3 1217 M d; L1 1414 m a
        Gd: M5 1185 M p; M4 1217 M p; M3 1544 m u; M2 1688 m u; N4 141 M d; N5 141 M d
        Ga: L2 1142 M d; L3 1115 M d; L1 1298 m a
        Pr: M5 931 M p; M4 951 M p; M3 1242 m u; M2 1337 m u; N4 114 M d; N5 114 M d
        Pt: M5 2122 M d; M4 2202 M d
        C: K 284 M a
        Pb: M5 2484 M d; M4 2586 M d
        Pa: L3 16733 M u; M4 3611 M u; M5 3442 M u; N6 371 M u; N7 360 M u; O4 94 M u; O5 94 M u; L1 21105 m u; L2 20314 m u; M1 5367 m u; M2 5001 m u; M3 4174 m u; N1 1387 m u; N2 1224 m u; N3 1007 m u; N4 743 m u; N5 708 m u; O2 310 m u; O1 223 m u
        Pd: M5 335 M d; M4 340 M d; M3 531 m u; M2 559 m u
        Cd: M5 404 M d; M4 411 M d; M3 616 m d; M2 651 m u
        Po: L3 13814 M u; M4 2798 M u; M5 2683 M u; O4 31 M u; O5 31 M u; L1 16939 m u; L2 16244 m u; M1 4149 m u; M2 3854 m u; M3 3302 m u; N1 995 m u; N2 851 m u
        Pm: L3 6459 M u; M4 1052 M p; M5 1027 M p; N4 120 m d; N5 121 m d; O2 24 M d; O3 24 M d; L1 7428 m u; L2 7013 m u; M1 1646 m a; M2 1471 m p; M3 1357 m p; N1 330 m a; N2 242 m p
        Ho: M5 1351 M p; M4 1391 M p; M3 1741 m u; M2 1923 m u; N4 161 M d; N5 161 M d
        Hf: M5 1662 M d; M4 1716 M d
        Hg: M5 2295 M d; M4 2385 M d
        Mg: K 1305 M a; L2 51 M p; L3 51 M p; L1 89 m u
        K: L3 294 M p; L2 296 M p; L1 377 m a
        Mn: M2 51 M d; L2 651 M p; L3 640 M p; M3 51 M d; L1 769 m a
        O: K 532 M a
        S: L2,3 165 M d; L1 229 m a
        W: M5 1809 M d; M4 1872 M d
        Zn: M2 87 m d; L2 1043 M d; L3 1020 M d; M3 87 m d; L1 1194 m a
        Eu: M5 1131 M p; M4 1161 M p; M3 1481 m u; M2 1614 m u; N4 134 M d; N5 134 M d
        Zr: M2 344 m p; M5 181 M d; M4 181 M d; L2 2307 M p; L3 2222 M p; M3 330 m p; L1 2532 m a
        Er: M5 1409 M p; M4 1453 M p; M3 1812 m u; M2 2006 m u; N4 168 M d; N5 168 M d
        Ni: M2 68 M d; L2 872 M p; L3 855 M p; M3 68 M d; L1 1008 m a
        Na: K 1072 M a; L2,3 31 M p; L1 63 m u
        Nb: M2 378 m p; M5 202.3 M d; M4 205 M d; L2 2465 M p; L3 2371 M p; M3 363 m p; L1 2698 m a
        Nd: M5 978 M p; M4 1000 M p; M3 1297 m u; M2 1403 m u; N4 118 M d; N5 118 M d
        Ne: K 867 M a
        Fr: L3 15031 M u; M4 3136 M u; M5 3000 M u; L1 18639 m u; L2 17907 m u; M1 4652 m u; M2 4327 m u; M3 3663 m u; N1 1153 m u; N2 980 m u; N3 810 m u; N4 603 m u; N5 577 m u
        Fe: K 7113 m u; L1 846 m a; L2 721 M p; L3 708 M p; M3 57 M d; M2 57 M d
        B: K 188 M a
        F: K 685 M a
        Sr: M2 280 m p; M5 134 M d; M4 134 M d; L2 2007 M p; L3 1940 M p; M3 269 m p; L1 2216 m a
        N: K 401 M a
        Kr: M5 89 M p; M4 89 M p; L2 1727 M d; L3 1675 M d; L1 1921 m a
        Si: K 1839 M a; L2 99.8 M p; L3 99.2 M p; L1 149.7 m a
        Sn: M5 485 M d; M4 494 M d; M3 714 m d; M2 756 m u
        Sm: M5 1080 M p; M4 1106 M p; M3 1420 m u; M2 1541 m u; N4 130 M d; N5 130 M d
        V: M2 38 M d; L2 521 M p; L3 513 M p; M3 38 M d; L1 628 m a
        Sc: M2 32 M d; L2 407 M p; L3 402 M p; M3 32 M d; L1 500 m a
        Sb: M5 528 M d; M4 537 M d; M3 766 m d; M2 812 m u
        Se: L2 1476 M d; L3 1436 M d; L1 1654 m a
        Co: M2 59 M d; L2 794 M p; L3 779 M p; M3 59 M d; L1 926 m a
        Cl: L2,3 200 M d; L1 270 m a
        Ca: L2 350 M p; L3 346 M p; L1 438 m a
        Ce: M5 883 M p; M4 901 M p; M3 1185 m u; M2 1273 m u; N4 110 M d; N5 110 M d
        Xe: M5 672 M d; M4 685 M d
        Tm: M5 1468 M p; M4 1515 M p; M3 1884 m u; M2 2090 m u; N4 180 M d; N5 180 M d
        Cs: M5 726 M p; M4 740 M p; M3 998 m u; M2 1065 m u; N4 78 M d; N5 78 M d
        Cr: M2 43 M d; L2 584 M p; L3 575 M p; M3 43 M d; L1 695 m a
        Cu: M2 74 M d; L2 951 M d; L3 931 M d; M3 74 M d; L1 1096 m a
        La: M5 832 M p; M4 849 M p; M3 1123 m u; M2 1204 m u; N4 99 M d; N5 99 M d
        Li: K 55 M a
        Tl: M5 2389 M d; M4 2485 M d
        Lu: M5 1588 M d; M4 1639 M d; M3 2024 m u; M2 2263 m u; N4 195 M d; N5 195 M d
        Th: M5 3332 M p; M4 3491 M p; O5 83 M d; O4 83 M d
        Ti: M2 35 M d; L2 462 M p; L3 456 M p; M3 35 M d; L1 564 m a
        Te: M5 572 M d; M4 582 M d; M3 819 m d; M2 870 m u
        Tb: M5 1241 M p; M4 1275 M p; M3 1611 m u; M2 1768 m u; N4 148 M d; N5 148 M d
        Tc: K 21044 M u; L2 2793 M p; L3 2677 M p; M4 256 M d; M5 253 M d; N2 39 M d; N3 39 M d; L1 3043 m a; M1 544 m a; M2 445 m p; M3 425 m p; N1 68 m a
        Ta: M5 1735 M d; M4 1793 M d
        Yb: M5 1528 M p; M4 1576 M d; M3 1950 m u; M2 2173 m u; N4 184 M d; N5 184 M d
        Dy: M5 1295 M p; M4 1332 M p; M3 1676 m u; M2 1842 m u; N4 154 M d; N5 154 M d
        I: M5 620 M d; M4 631 M d; M3 875 m d; M2 930 m u
        U: M5 3552 M p; M4 3728 M p; O5 96 M d; O4 96 M d
        Y: M2 312 m p; M5 160 M d; M4 160 M d; L2 2155 M p; L3 2080 M p; M3 300 m p; L1 2372 m a
        Ac: M5 3219 M u; M4 3370 M u; L3 15871 M u; L1 19840 m u; L2 19083 m u; M1 5002 m u; M2 4656 m u; M3 3909 m u; N1 1269 m u; N2 1080 m u; N3 890 m u; N4 675 m u
        Ag: M5 367 M d; M4 373 M d; M3 571 m d; M2 602 m d
        Ir: M5 2040 M d; M4 2116 M d
        Al: K 1560 M a; L2,3 73 M p; L1 118 m a
        As: L2 1359 M d; L3 1323 M d; L1 1526 m a
        Ar: L2,3 245 M d; L1 320 m a
        Au: M5 2206 M d; M4 2291 M d
        At: L3 14214 M u; M4 2908 M u; M5 2787 M u; L1 17493 m u; L2 16785 m u; M1 4317 m u; M2 4008 m u; M3 3426 m u; N1 1042 m u; N2 886 m u; N3 740 m u; N4 879 m u; N5 533 m u
        In: M5 443 M d; M4 451 M d; M3 664 m d; M2 702 m u
        Mo: M2 410 m p; M5 227 M d; M4 228 M d; L2 2625 M p; L3 2520 M p; M3 392 m p; L1 2866 m a
        Am: L3 18504 M u; M4 4092 M u; M5 3887 M u; O4 116 M u; O5 103 M u; L1 23773 m u; L2 22944 m u; M1 6121 m u; M2 5710 m u; M3 4667 m u; N1 1617 m u; N2 1412 m u; N3 1136 m u; N4 879 m u; N5 828 m u
        Np: L3 17610 M u; M4 3850 M u; M5 3666 M u; N6 415 M u; N7 404 M u; O4 109 M u; O5 101 M u; L1 22427 m u; L2 21601 m u; M1 5723 m u; M2 5366 m u; M3 4435 m u; N1 1501 m u; N2 1328 m u; N3 1087 m u; N4 816 m u; N5 770 m u; O2 283 m u; O1 206 m u
        Pu: L3 18057 M u; M4 3973 M u; M5 3778 M u; N6 446 M u; N7 432 M u; O4 116 M u; O5 105 M u; L1 23097 m u; L2 22266 m u; M1 5933 m u; M2 5541 m u; M3 4557 m u; N1 1559 m u; N2 1372 m u; N3 1115 m u; N4 849 m u; N5 801 m u; O1 352 m u; O2 274 m u; O3 207 m u
        """
}
