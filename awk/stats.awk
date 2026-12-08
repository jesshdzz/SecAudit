# Resumen de results.tsv (7 campos separados por tab; otras líneas se ignoran).
# Salida clave=valor, una por línea, en este orden:
#   total        checks válidos
#   ok fail warn skip   checks por estado
#   hallazgos    FAIL + WARN
#   sev_CRITICA sev_ALTA sev_MEDIA sev_BAJA   hallazgos por severidad
#   mod_<modulo> hallazgos por módulo (orden de primera aparición, incluye 0)
#   score        0-100 (pesos CRITICA 10, ALTA 6, MEDIA 3, BAJA 1; WARN vale la
#                mitad; SKIP excluido) o '-' si no hay checks evaluables
#   score_<modulo>  igual que score, por módulo (mismo orden que mod_)
BEGIN {
  FS = "\t"
  peso["CRITICA"] = 10; peso["ALTA"] = 6; peso["MEDIA"] = 3; peso["BAJA"] = 1
  total = nm = num = den = 0
  split("OK FAIL WARN SKIP", st, " ")
  for (i = 1; i <= 4; i++) cnt[st[i]] = 0
  split("CRITICA ALTA MEDIA BAJA", sv, " ")
  for (i = 1; i <= 4; i++) sev[sv[i]] = 0
}
NF != 7 { next }
{
  total++
  cnt[$4]++
  if (!($2 in hall)) { mods[++nm] = $2; hall[$2] = mnum[$2] = mden[$2] = 0 }
  if ($4 == "FAIL" || $4 == "WARN") { hall[$2]++; sev[$3]++ }
  if ($4 != "SKIP") {
    den += peso[$3]; mden[$2] += peso[$3]
    if ($4 == "OK") { num += peso[$3]; mnum[$2] += peso[$3] }
    else if ($4 == "WARN") { num += peso[$3] / 2; mnum[$2] += peso[$3] / 2 }
  }
}
END {
  printf "total=%d\n", total
  printf "ok=%d\nfail=%d\nwarn=%d\nskip=%d\n", cnt["OK"], cnt["FAIL"], cnt["WARN"], cnt["SKIP"]
  printf "hallazgos=%d\n", cnt["FAIL"] + cnt["WARN"]
  printf "sev_CRITICA=%d\nsev_ALTA=%d\nsev_MEDIA=%d\nsev_BAJA=%d\n", sev["CRITICA"], sev["ALTA"], sev["MEDIA"], sev["BAJA"]
  for (i = 1; i <= nm; i++) printf "mod_%s=%d\n", mods[i], hall[mods[i]]
  if (den == 0) print "score=-"
  else printf "score=%d\n", 100 * num / den + 0.5
  for (i = 1; i <= nm; i++) {
    if (mden[mods[i]] == 0) printf "score_%s=-\n", mods[i]
    else printf "score_%s=%d\n", mods[i], 100 * mnum[mods[i]] / mden[mods[i]] + 0.5
  }
}
