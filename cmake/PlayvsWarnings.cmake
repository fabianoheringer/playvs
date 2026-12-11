# Avisos tratados como erro e matemática de ponto flutuante igual entre compiladores
# (spec 0002, R10: sem contração FMA, soma em ordem fixa).
function(playvs_set_compile_options target)
  if(MSVC)
    target_compile_options(${target} PRIVATE /W4 /WX /permissive- /fp:precise /utf-8)
  else()
    target_compile_options(${target} PRIVATE -Wall -Wextra -Wpedantic -Werror -ffp-contract=off)
  endif()
  if(PLAYVS_RTSAN)
    # -Wfunction-effects reclama de toda chamada sem anotação dentro de PV_REALTIME;
    # o RealtimeSanitizer confere em tempo de execução, então fica como aviso.
    target_compile_options(${target} PRIVATE -fsanitize=realtime -Wno-error=function-effects)
    target_link_options(${target} PRIVATE -fsanitize=realtime)
  endif()
  if(PLAYVS_TSAN)
    target_compile_options(${target} PRIVATE -fsanitize=thread -g)
    target_link_options(${target} PRIVATE -fsanitize=thread)
  endif()
endfunction()
