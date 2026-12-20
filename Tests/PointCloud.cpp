#include "../Modules/PointCloud/vendor/lazperf/writers.hpp"
#include <cassert>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iterator>
#include <string>
#include <vector>

extern "C" int orbit_cloud_read(const char *, size_t, float **, size_t *);
static void check(const std::vector<char> &bytes, size_t expected) {
    float *out=nullptr; size_t n=0;
    assert(orbit_cloud_read(bytes.data(),bytes.size(),&out,&n)==0 && n==expected);
    assert(out[0]==0 && out[1]==0 && out[2]==0);
    assert(out[3]==1 && out[4]==0 && out[5]==0);
    if (n>1) assert(out[6]==1 && out[7]==2 && out[8]==3);
    free(out);
}
template<class T> static void put(std::vector<char> &v, T x) {
    auto p=reinterpret_cast<const char *>(&x); v.insert(v.end(),p,p+sizeof(x));
}
int main(int argc, char **argv) {
    assert(argc==2);
    std::string path=std::string(argv[1])+"/synthetic.laz";
    lazperf::writer::named_file::config config;
    config.pdrf=2;
    {
        lazperf::writer::named_file writer(path,config);
        char record[26] {};
        uint16_t red=65535;
        memcpy(record+20,&red,2);
        writer.writePoint(record);
        int32_t xyz[]={1,2,3};
        memcpy(record,xyz,12);
        writer.writePoint(record);
        writer.close();
    }
    std::ifstream in(path,std::ios::binary);
    std::vector<char> laz((std::istreambuf_iterator<char>(in)),{});
    check(laz,2);
    // Reuse the generated header to build an uncompressed LAS 1.2 fixture.
    std::vector<char> las(laz.begin(),laz.begin()+227);
    auto set=[&](size_t offset, auto value) { memcpy(las.data()+offset,&value,sizeof(value)); };
    las[25]=2;
    set(94,uint16_t(227)); set(96,uint32_t(227)); set(100,uint32_t(0));
    las[104]=2; set(105,uint16_t(26)); set(107,uint32_t(2));
    for (int i=0;i<2;i++) {
        std::vector<char> record(26);
        int32_t xyz[]={i,i*2,i*3}; memcpy(record.data(),xyz,12);
        uint16_t red=65535; memcpy(record.data()+20,&red,2);
        las.insert(las.end(),record.begin(),record.end());
    }
    check(las,2);
    std::string header="VERSION .7\nFIELDS x y z rgb\nSIZE 4 4 4 4\nTYPE F F F U\nCOUNT 1 1 1 1\nWIDTH 2\nHEIGHT 1\nPOINTS 2\nDATA ";
    std::string ascii=header+"ascii\n0 0 0 16711680\n1 2 3 16711680\n";
    check({ascii.begin(),ascii.end()},2);
    std::string binhead=header+"binary\n";
    std::vector<char> bin(binhead.begin(),binhead.end());
    for (int i=0;i<2;i++) {
        put(bin,float(i)); put(bin,float(i*2)); put(bin,float(i*3)); put(bin,uint32_t(0xff0000));
    }
    check(bin,2);
    std::string cmphead=header+"binary_compressed\n";
    std::vector<char> cmp(cmphead.begin(),cmphead.end()), planar;
    for (int j=0;j<3;j++) for (int i=0;i<2;i++) put(planar,float(i*(j+1)));
    for (int i=0;i<2;i++) put(planar,uint32_t(0xff0000));
    put(cmp,uint32_t(planar.size()+1)); put(cmp,uint32_t(planar.size()));
    cmp.push_back(char(planar.size()-1)); cmp.insert(cmp.end(),planar.begin(),planar.end());
    check(cmp,2);
    cmp.pop_back(); float *p=nullptr; size_t n=0;
    assert(orbit_cloud_read(cmp.data(),cmp.size(),&p,&n)!=0);
    laz.resize(100); assert(orbit_cloud_read(laz.data(),laz.size(),&p,&n)!=0);
}
