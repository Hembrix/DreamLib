import { configureStore } from "@reduxjs/toolkit";
import {DreamLibApi} from '../components/DreamLibApi/DreamLibApi'

export const store = configureStore({
    reducer: {
        [DreamLibApi.reducerPath]:DreamLibApi.reducer
    
    },
    middleware: (getDefaultMeiddlwere) => getDefaultMeiddlwere().concat(DreamLibApi.middleware)
})