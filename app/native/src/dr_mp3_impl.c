/* Implementação do dr_mp3 (decodificador de MP3, domínio público ou MIT-0), compilada à parte e
   sem os avisos do playvs (código de terceiros). Só a importação usa (spec 0004, R33). */
#define DR_MP3_IMPLEMENTATION
/* Decodifica direto em float: pico acima de 0 dBFS passa inteiro (sem isso sai em 16 bits, cortado). */
#define DR_MP3_FLOAT_OUTPUT
#include "dr_mp3.h"
