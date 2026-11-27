{
  lib,
  stdenv,
  fetchurl,
  readline,
}:
stdenv.mkDerivation rec {
  pname = "cifer";
  version = "1.2.0";
  src = fetchurl {
    url = "https://storage.googleapis.com/google-code-archive-downloads/v2/code.google.com/cifer/cifer-${version}.tar.gz";
    sha256 = "436816c1f9112b8b80cf974596095648d60ffd47eca8eb91fdeb19d3538ea793";
  };
  buildInputs = [ readline ];
  env.NIX_CFLAGS_COMPILE = "-std=gnu17";
  makeFlags = [ "prefix=$(out)" ] ++ lib.optional stdenv.hostPlatform.isDarwin "CC=clang";
  postPatch = ''
    substituteInPlace Makefile \
      --replace-fail '-o $@ $(objects)' '-o $@ $(objects) $(LINKLIBS)' \
      --replace-fail '$(CFLAGS) $(LINKLIBS)' '$(CFLAGS)'
  '';
  meta = {
    license = lib.licenses.gpl3Plus;
    mainProgram = "cifer";
    platforms = lib.platforms.unix;
  };
}
