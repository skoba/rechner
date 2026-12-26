import Rechner

/-- 標準入力の1行を1件の要求（JSON）として読み、1行の結果（JSON）を返す。 -/
partial def serve (input output : IO.FS.Stream) : IO Unit := do
  let line ← input.getLine
  if line.isEmpty then return
  unless line.trimAscii.isEmpty do
    output.putStrLn (Rechner.respond line).compress
    output.flush
  serve input output

def main : IO Unit := do serve (← IO.getStdin) (← IO.getStdout)
