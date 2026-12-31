import std/os
import ../src/lyra/app/updates
import ../src/lyra/engine/workspace
let data=bundle(Version,readFile("bin" / "lyracore.exe"),readFile("bin" / Product))
discard unpack(data,Version)
writeFile("bin" / Package,data)
