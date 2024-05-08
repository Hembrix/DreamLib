import { createApi, fetchBaseQuery } from "@reduxjs/toolkit/query/react";

export const DreamLibApi = createApi({
    reducerPath:'titles',
    baseQuery: fetchBaseQuery({
        baseUrl:'http://127.0.0.1:8000'
    }),
    endpoints: build => ({
        GetTitleList: build.query({
                query: () =>({
                    url: 'titles'
                })
        })
    })
})