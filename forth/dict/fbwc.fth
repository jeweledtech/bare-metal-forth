\ ============================================
\ CATALOG: FBWC
\ CATEGORY: video
\ PLATFORM: x86
\ SOURCE: hand-written
\ CONFIDENCE: medium
\ ============================================
\
\ The framebuffer mapped write-combining.
\ The firmware's MTRRs may call its memory
\ uncached, and then every byte written to
\ it is a write of its own. The kernel's
\ FB-WC turns paging on with a map in which
\ every address is itself, and gives the
\ framebuffer's pages the write-combining
\ type through PAT entry 1; FB-WC-OFF
\ undoes only what FB-WC set. The MTRRs are
\ read, never written. The kernel turns it
\ on at boot (FB-WC-BOOT) unless the boot's
\ command line says nowc.
\
\ The registers, the checks, the tables'
\ builder and both changes are kernel words
\ (private TASK_FB_WC, owner ruling WE6).
\ This vocabulary names the tables' slot
\ and their entries, for the suites:
\   S" FBWC" LOAD-VOCAB
\   USING FBWC
\   5 WC-PD @ .   ( directory entry 5 )
\
\ No word leaves protected mode; one that
\ does must run FB-WC-OFF first.
\
\ Intel's manual, volume 3A (253668):
\ 11.5.2.2 table 11-7, 11.11.8, 11.11.9,
\ 11.12.3 and 11.12.4.
\
\ ============================================

VOCABULARY FBWC
FBWC DEFINITIONS
HEX

\ the tables' usual slot and size (REGION)
27F0000 CONSTANT WC-USUAL
4000 CONSTANT WC-SIZE
\ directory entry i; 4 KB table t (0: the
\ first 4 MB's)
: WC-PD ( i -- a ) 4 * WC-BASE @ + ;
: WC-PT ( t -- a ) 1+ 1000 * WC-BASE @ + ;

FORTH DEFINITIONS
DECIMAL
