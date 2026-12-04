// Общий радиальный контур ткани и анатомии. Все углы в локальном Y-up.
// Производная нужна для корректной нормали на боках псевдоподий.
vec2 gel_contour(vec2 n, vec4 c12, vec4 c34, vec4 c56, vec4 c78, float mean)
{
    vec2 h2=tissue_complex(n,n);
    vec2 h3=tissue_complex(h2,n);
    vec2 h4=tissue_complex(h2,h2);
    vec2 h5=tissue_complex(h4,n);
    vec2 h6=tissue_complex(h3,h3);
    vec2 h7=tissue_complex(h4,h3);
    vec2 h8=tissue_complex(h4,h4);
    float radius=mean+dot(c12,vec4(n,h2))+dot(c34,vec4(h3,h4))
        +dot(c56,vec4(h5,h6))+dot(c78,vec4(h7,h8));
    float slope=dot(c12,vec4(-n.y,n.x,-2.0*h2.y,2.0*h2.x))
        +dot(c34,vec4(-3.0*h3.y,3.0*h3.x,-4.0*h4.y,4.0*h4.x))
        +dot(c56,vec4(-5.0*h5.y,5.0*h5.x,-6.0*h6.y,6.0*h6.x))
        +dot(c78,vec4(-7.0*h7.y,7.0*h7.x,-8.0*h8.y,8.0*h8.x));
    return vec2(radius,slope);
}
