\ ============================================
\ CATALOG: FBWC
\ CATEGORY: video
\ PLATFORM: x86
\ SOURCE: hand-written
\ CONFIDENCE: medium
\ ============================================
\
\ The framebuffer mapped write-combining.
\ The names only yet: no word here reads
\ or changes anything.
\
\ ============================================

VOCABULARY FBWC
FBWC DEFINITIONS
HEX

27F0000 CONSTANT WC-USUAL
4000 CONSTANT WC-SIZE
VARIABLE WC-BASE
VARIABLE WC-P0
VARIABLE WC-ON
VARIABLE WC-C4
: WC-CR0@ ( -- x ) 0 ;
: WC-CR3@ ( -- x ) 0 ;
: WC-CR4@ ( -- x ) 0 ;
: WC-MSR@ ( msr -- lo hi ) DROP 0 0 ;
: WC-PD ( i -- a ) DROP WC-BASE ;
: WC-PT ( t -- a ) DROP WC-BASE ;
: WC-BUILD ( fb pages -- ) 2DROP ;
: WC-CPU? ( edx -- f ) DROP 0 ;
: WC-PG? ( cr0 -- f ) DROP 0 ;
: WC-PAE? ( cr4 -- f ) DROP 0 ;
: WC-LME? ( efer-lo -- f ) DROP 0 ;
: WC-LOW? ( fb -- f ) DROP 0 ;
: WC-SMALL? ( basehi masklo maskhi -- f )
    2DROP DROP 0 ;
: WC-MTRR? ( -- f ) 0 ;
: WC-PAGES ( -- n ) 0 ;
: FB-WC? ( -- f ) 0 ;
: FB-WC ( -- f ) 0 ;
: FB-WC-OFF ( -- f ) 0 ;

FORTH DEFINITIONS
DECIMAL
