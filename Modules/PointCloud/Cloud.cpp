#include "vendor/lazperf/readers.hpp"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <cstdlib>
#include <cstdint>
#include <limits>
#include <sstream>
#include <string>
#include <vector>
#include <map>

namespace {
constexpr uint64_t limit = 1000000;
constexpr uint64_t inputLimit = 100000000;
struct Failure { int status; };
void require(bool condition) { if (!condition) throw Failure{1}; }
template<class T> T read(const char *p) { T v; std::memcpy(&v, p, sizeof(v)); return v; }
struct Cloud {
    std::vector<float> values;
    double origin[3] {};
    bool first = true;
    void add(double x, double y, double z, double r, double g, double b) {
        if (!std::isfinite(x) || !std::isfinite(y) || !std::isfinite(z)) return;
        if (first) { origin[0]=x; origin[1]=y; origin[2]=z; first=false; }
        double xyz[] = {x-origin[0], y-origin[1], z-origin[2]};
        for (double v : xyz) if (!std::isfinite(v) || std::abs(v)>1e30) return;
        for (double v : xyz) values.push_back(static_cast<float>(v));
        for (double v : {r,g,b}) values.push_back(static_cast<float>(std::clamp(std::isfinite(v) ? v : 1., 0., 1.)));
    }
};
uint64_t stride(uint64_t count) {
    if (count > inputLimit) throw Failure{3};
    return std::max<uint64_t>(1, (count+limit-1)/limit);
}
void las(const char *data, size_t size, Cloud &cloud) {
    require(size >= 227);
    unsigned minor = static_cast<unsigned char>(data[25]);
    require(data[24] == 1 && minor >= 2 && minor <= 4);
    if (minor == 4) require(size >= 375);
    uint8_t raw = data[104], format = raw & 63;
    bool compressed = raw & 128;
    if (format > 10) throw Failure{4};
    static const int lengths[] = {20,28,26,34,57,63,30,36,38,59,67};
    int length = read<uint16_t>(data+105);
    size_t offset = read<uint32_t>(data+96);
    uint64_t count = minor == 4 ? read<uint64_t>(data+247) : read<uint32_t>(data+107);
    require(length >= lengths[format] && offset <= size);
    uint64_t step = stride(count);
    if (!compressed) require(count <= (size-offset)/length);
    double scale[3], base[3];
    for (int i=0;i<3;i++) {
        scale[i]=read<double>(data+131+i*8); base[i]=read<double>(data+155+i*8);
        require(std::isfinite(scale[i]) && scale[i]>0 && std::isfinite(base[i]));
    }
    int rgb = format == 2 ? 20 : (format == 3 || format == 5) ? 28 :
              (format == 7 || format == 8 || format == 10) ? 30 : -1;
    uint16_t maxColor = 0;
    auto append = [&](const char *p) {
        double xyz[3];
        for (int i=0;i<3;i++) xyz[i]=read<int32_t>(p+i*4)*scale[i]+base[i];
        double c[3] = {0.91,0.89,0.84};
        if (rgb>=0) {
            uint16_t values[] = {read<uint16_t>(p+rgb),read<uint16_t>(p+rgb+2),read<uint16_t>(p+rgb+4)};
            for (int i=0;i<3;i++) {
                maxColor=std::max(maxColor,values[i]);
                c[i]=values[i]/65535.;
            }
        }
        cloud.add(xyz[0],xyz[1],xyz[2],c[0],c[1],c[2]);
    };
    if (compressed) {
        if (!(format <= 3 || (format >= 6 && format <= 8))) throw Failure{4};
        // Bound VLR traversal and chunk table allocations before entering the library.
        size_t pos=read<uint16_t>(data+94);
        require(pos >= 227 && pos <= offset);
        uint32_t vlrs=read<uint32_t>(data+100);
        require(vlrs <= (offset-pos)/54);
        for (uint32_t i=0;i<vlrs;i++) {
            require(pos+54<=offset);
            size_t n=read<uint16_t>(data+pos+20);
            require(n<=offset-pos-54); pos+=54+n;
        }
        require(size-offset>=8);
        int64_t table=read<int64_t>(data+offset);
        require(table >= 0 && static_cast<uint64_t>(table)<=size-8);
        uint32_t chunks=read<uint32_t>(data+table+4);
        require(chunks>0 && chunks<=count && chunks<=1000000);
        lazperf::reader::mem_file reader(const_cast<char *>(data), size);
        require(reader.pointCount()==count);
        std::vector<char> record(length);
        for (uint64_t i=0;i<count;i++) {
            reader.readPoint(record.data());
            if (i%step==0) append(record.data());
        }
    } else {
        for (uint64_t i=0;i<count;i+=step) append(data+offset+i*length);
    }
    // Treat channels as 8-bit only when all sampled RGB values fit in 8 bits.
    if (rgb>=0 && maxColor>0 && maxColor<=255) {
        for (size_t i=0;i<cloud.values.size();i+=6)
            for (size_t j=3;j<6;j++) cloud.values[i+j]*=257.f;
    }
}
// PCL binary_compressed uses LZF and structure-of-arrays storage.
void lzf(const char *src, size_t size, std::vector<char> &dst) {
    size_t i=0, out=0;
    while (i<size) {
        unsigned ctrl=static_cast<unsigned char>(src[i++]);
        if (ctrl<32) {
            size_t n=ctrl+1;
            require(n<=size-i && n<=dst.size()-out);
            std::memcpy(dst.data()+out,src+i,n); i+=n; out+=n;
        } else {
            size_t n=ctrl>>5, offset=(ctrl&31)<<8;
            if (n==7) { require(i<size); n+=static_cast<unsigned char>(src[i++]); }
            require(i<size); offset+=static_cast<unsigned char>(src[i++])+1; n+=2;
            require(offset<=out && n<=dst.size()-out);
            for (size_t j=0;j<n;j++) { dst[out]=dst[out-offset]; out++; }
        }
    }
    require(out==dst.size());
}
struct Field { std::string name; int size=0, count=1; char type=0; size_t offset=0, plane=0; };
double number(const char *p, const Field &f) {
    if (f.type=='F' && f.size==4) return read<float>(p);
    if (f.type=='F' && f.size==8) return read<double>(p);
    if (f.type=='I') {
        if (f.size==1) return read<int8_t>(p);
        if (f.size==2) return read<int16_t>(p);
        if (f.size==4) return read<int32_t>(p);
    }
    if (f.type=='U') {
        if (f.size==1) return read<uint8_t>(p);
        if (f.size==2) return read<uint16_t>(p);
        if (f.size==4) return read<uint32_t>(p);
    }
    throw Failure{4};
}
void pcd(const char *data, size_t size, Cloud &cloud) {
    std::vector<std::string> names;
    std::vector<int> sizes, counts;
    std::vector<char> types;
    uint64_t width=0,height=1,points=0;
    bool havePoints=false;
    std::string mode;
    size_t pos=0;
    while (pos<size && pos<65536) {
        size_t end=pos;
        while (end<size && end<65536 && data[end]!='\n') end++;
        require(end<size && end<65536);
        std::istringstream line(std::string(data+pos,end-pos)); pos=end+1;
        std::string key; line>>key;
        if (key=="FIELDS" || key=="FIELD") { std::string s; while(line>>s) names.push_back(s); }
        else if (key=="SIZE") { int v; while(line>>v) sizes.push_back(v); }
        else if (key=="TYPE") { char v; while(line>>v) types.push_back(v); }
        else if (key=="COUNT") { int v; while(line>>v) counts.push_back(v); }
        else if (key=="WIDTH") line>>width;
        else if (key=="HEIGHT") line>>height;
        else if (key=="POINTS") { line>>points; havePoints=true; }
        else if (key=="DATA") { line>>mode; break; }
    }
    require(!names.empty() && names.size()<=128 && sizes.size()==names.size() && types.size()==names.size());
    if (counts.empty()) counts.assign(names.size(),1);
    require(counts.size()==names.size());
    if (!havePoints) { require(height && width<=inputLimit/height); points=width*height; }
    require(points>0);
    uint64_t step=stride(points);
    std::vector<Field> fields;
    size_t row=0;
    for (size_t i=0;i<names.size();i++) {
        require((sizes[i]==1 || sizes[i]==2 || sizes[i]==4 || sizes[i]==8) &&
                counts[i]>0 && counts[i]<=1024 && (types[i]=='F'||types[i]=='I'||types[i]=='U'));
        fields.push_back({names[i],sizes[i],counts[i],types[i],row,0});
        row+=sizes[i]*counts[i];
    }
    require(row>0 && row<=65536);
    int x=-1,y=-1,z=-1,rgb=-1;
    for (size_t i=0;i<fields.size();i++) {
        if (names[i]=="x") x=i;
        if (names[i]=="y") y=i;
        if (names[i]=="z") z=i;
        if (names[i]=="rgb" || names[i]=="rgba") rgb=i;
    }
    require(x>=0 && y>=0 && z>=0);
    if (rgb>=0) require(fields[rgb].size==4);
    auto add = [&](auto value, auto color) {
        uint32_t c=rgb<0 ? 0 : color(rgb);
        cloud.add(value(x),value(y),value(z),rgb<0 ? .91 : ((c>>16)&255)/255.,
                  rgb<0 ? .89 : ((c>>8)&255)/255.,rgb<0 ? .84 : (c&255)/255.);
    };
    if (mode=="ascii") {
        std::istringstream stream(std::string(data+pos,size-pos));
        for (uint64_t i=0;i<points;i++) {
            std::vector<double> vals(fields.size());
            uint32_t color=0;
            for (size_t j=0;j<fields.size();j++) for(int k=0;k<fields[j].count;k++) {
                std::string token; require(bool(stream>>token));
                if (k==0 && (int)j==rgb) {
                    if (fields[j].type=='F') { float f=std::stof(token); std::memcpy(&color,&f,4); }
                    else color=static_cast<uint32_t>(std::stoull(token));
                } else if (k==0 && ((int)j==x || (int)j==y || (int)j==z)) vals[j]=std::stod(token);
            }
            if (i%step==0) add([&](int j){return vals[j];},[&](int){return color;});
        }
        return;
    }
    const char *body=data+pos;
    std::vector<char> expanded;
    bool planes=mode=="binary_compressed";
    if (planes) {
        require(size-pos>=8);
        uint32_t packed=read<uint32_t>(body), unpacked=read<uint32_t>(body+4);
        require(packed<=size-pos-8 && points<=512*1024*1024/row && unpacked==points*row);
        expanded.resize(unpacked); lzf(body+8,packed,expanded); body=expanded.data();
        size_t plane=0;
        for (auto &f: fields) { f.plane=plane; plane+=points*f.size*f.count; }
    } else {
        require(mode=="binary" && points<=(size-pos)/row);
    }
    for (uint64_t i=0;i<points;i+=step) {
        auto ptr=[&](int j) { const auto &f=fields[j]; return body+(planes ? f.plane+i*f.size*f.count : i*row+f.offset); };
        add([&](int j){return number(ptr(j),fields[j]);},[&](int j){return read<uint32_t>(ptr(j));});
    }
}
}
// Output contains interleaved x,y,z,r,g,b floats. Caller owns malloc allocation.
extern "C" int orbit_cloud_read(const char *data, size_t size, float **output, size_t *count) {
    if (!data || !output || !count || size<4) return 1;
    *output=nullptr; *count=0;
    try {
        Cloud cloud;
        if (!std::memcmp(data,"LASF",4)) las(data,size,cloud);
        else pcd(data,size,cloud);
        if (cloud.values.empty()) return 1;
        auto p=static_cast<float *>(std::malloc(cloud.values.size()*sizeof(float)));
        if (!p) return 3;
        std::memcpy(p,cloud.values.data(),cloud.values.size()*sizeof(float));
        *output=p; *count=cloud.values.size()/6;
        return 0;
    } catch (Failure f) { return f.status; }
      catch (const std::bad_alloc &) { return 3; }
      catch (...) { return 1; }
}
