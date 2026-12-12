# Grava o commit do motor em OUT (playvs_commit.h) a cada build, só quando muda, para o log e o
# relatório mostrarem o commit compilado, não o de quando o CMake foi configurado.
# Uso: cmake -DSRC=<pasta do repositório> -DOUT=<arquivo> [-DGIT=<git>] -P write_commit.cmake
set(commit "desconhecido")
if(GIT)
  execute_process(COMMAND "${GIT}" rev-parse --short=12 HEAD
    WORKING_DIRECTORY "${SRC}"
    OUTPUT_VARIABLE out OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET
    RESULT_VARIABLE res)
  if(res EQUAL 0 AND out)
    set(commit "${out}")
    execute_process(COMMAND "${GIT}" status --porcelain --untracked-files=no
      WORKING_DIRECTORY "${SRC}"
      OUTPUT_VARIABLE dirty OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET)
    if(dirty)
      set(commit "${commit}-modificado")
    endif()
  endif()
endif()
set(content "// Gerado a cada build por engine/cmake/write_commit.cmake.\n#define PLAYVS_COMMIT \"${commit}\"\n")
if(EXISTS "${OUT}")
  file(READ "${OUT}" old)
else()
  set(old "")
endif()
if(NOT old STREQUAL content)
  file(WRITE "${OUT}" "${content}")
endif()
