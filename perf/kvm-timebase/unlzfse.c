#include <lzfse.h>
#include <stdio.h>
#include <stdlib.h>
int main(int c,char**v){FILE*f=fopen(v[1],"rb");fseek(f,0,2);long n=ftell(f);rewind(f);unsigned char*i=malloc(n);fread(i,1,n,f);
size_t cap=64<<20;unsigned char*o=malloc(cap);size_t m=lzfse_decode_buffer(o,cap,i,n,NULL);FILE*g=fopen(v[2],"wb");fwrite(o,1,m,g);printf("%zu\n",m);}
