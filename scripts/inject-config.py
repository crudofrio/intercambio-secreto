#!/usr/bin/env python3
"""Pega la URL y la clave anon en la copia que se publica, si existen como secretos."""

import os
import pathlib
import sys

url = os.environ.get("SUPABASE_URL", "").strip()
key = os.environ.get("SUPABASE_ANON_KEY", "").strip()
path = pathlib.Path("public/js/config.js")

if not url and not key:
    print("Sin secretos de Supabase: se publica public/js/config.js tal como está en el repo.")
    sys.exit(0)

if not url or not key:
    sys.exit("Define los dos secretos, SUPABASE_URL y SUPABASE_ANON_KEY, o ninguno.")

if any(char in url or char in key for char in "\"'\n\r\\"):
    sys.exit("La URL o la clave tiene un carácter que no se puede pegar en config.js.")

text = path.read_text(encoding="utf-8")
if "https://TU-PROYECTO.supabase.co" not in text or "TU-ANON-KEY" not in text:
    sys.exit("config.js ya no tiene los marcadores. No mezcles secretos con un archivo ya editado.")

path.write_text(
    text.replace("https://TU-PROYECTO.supabase.co", url).replace("TU-ANON-KEY", key),
    encoding="utf-8",
)
print("Claves de Supabase inyectadas en la copia que se publica.")
