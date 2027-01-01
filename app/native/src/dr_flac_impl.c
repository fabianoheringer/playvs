/* Implementação do dr_flac (decodificador de FLAC, domínio público ou MIT-0), compilada à parte e
   sem os avisos do playvs (código de terceiros). Só a importação usa (spec 0016, R4). */
#define DR_FLAC_IMPLEMENTATION
#define DR_FLAC_NO_OGG
#include "dr_flac.h"
